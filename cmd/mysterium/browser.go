package main

import (
	"bufio"
	"context"
	"errors"
	"fmt"
	"net/url"
	"os"
	"os/exec"
	"strings"
	"time"

	"github.com/chromedp/cdproto/network"
	"github.com/chromedp/cdproto/page"
	"github.com/chromedp/chromedp"
)

const ddbLoginURL = "https://www.dndbeyond.com/login"

func ephemeralLoginArgs(profile, location string) []string {
	return []string{
		"--user-data-dir=" + profile,
		"--no-first-run",
		"--no-default-browser-check",
		"--disable-background-mode",
		"--new-window",
		location,
	}
}

func temporaryProfile(prefix string) (string, func(), error) {
	profile, err := os.MkdirTemp("", prefix)
	if err != nil {
		return "", nil, err
	}
	return profile, func() { _ = os.RemoveAll(profile) }, nil
}

func captureBrowserSession(ctx context.Context, executable, profile string) (storageState, error) {
	if profile == "" {
		return storageState{}, errors.New("temporary browser profile is required for local capture")
	}
	allocatorContext, cancelAllocator := chromedp.NewExecAllocator(ctx,
		chromedp.ExecPath(executable),
		chromedp.UserDataDir(profile),
		chromedp.Headless,
		chromedp.NoFirstRun,
		chromedp.NoDefaultBrowserCheck,
	)
	defer cancelAllocator()

	browserContext, cancelBrowser := chromedp.NewContext(allocatorContext)
	defer cancelBrowser()
	fmt.Fprintln(os.Stderr, "Verifying the completed D&D Beyond login...")
	var initialLocation string
	if err := chromedp.Run(browserContext,
		network.Enable(),
		chromedp.Navigate("https://www.dndbeyond.com"),
		page.BringToFront(),
		chromedp.Location(&initialLocation),
		chromedp.Sleep(2*time.Second),
	); err != nil {
		return storageState{}, fmt.Errorf("verify D&D Beyond login: %w", err)
	}
	if !isDDBLocation(initialLocation) {
		return storageState{}, errors.New("D&D Beyond redirected away during login verification")
	}
	var location string
	var signedIn bool
	script := `(() => !Array.from(document.querySelectorAll('a,button')).some((el) => ['sign in','log in'].includes((el.textContent || '').trim().toLowerCase())))()`
	if err := chromedp.Run(browserContext, chromedp.Location(&location), chromedp.Evaluate(script, &signedIn)); err != nil {
		return storageState{}, fmt.Errorf("inspect D&D Beyond login: %w", err)
	}
	if !isAuthenticatedDDBLocation(location, signedIn) {
		return storageState{}, errors.New("D&D Beyond is not signed in; complete authentication in the uncontrolled browser window before continuing")
	}
	var cookies []*network.Cookie
	if err := chromedp.Run(browserContext, chromedp.ActionFunc(func(actionContext context.Context) error {
		var cookieErr error
		cookies, cookieErr = network.GetCookies().WithURLs([]string{
			"https://www.dndbeyond.com", "https://character-service.dndbeyond.com",
		}).Do(actionContext)
		return cookieErr
	})); err != nil {
		return storageState{}, fmt.Errorf("read D&D Beyond cookies: %w", err)
	}
	localStorage := map[string]string{}
	if err := chromedp.Run(browserContext, chromedp.Evaluate(`Object.fromEntries(Object.entries(localStorage))`, &localStorage)); err != nil {
		return storageState{}, fmt.Errorf("read D&D Beyond local storage: %w", err)
	}
	return stateFromBrowser(cookies, localStorage)
}

func loginWithTemporaryProfile(ctx context.Context, executable string, reader *bufio.Reader) (storageState, error) {
	profile, cleanup, err := temporaryProfile("mysterium-browser-")
	if err != nil {
		return storageState{}, fmt.Errorf("create temporary browser profile: %w", err)
	}
	defer cleanup()
	location, err := desktopStartPage(profile)
	if err != nil {
		return storageState{}, fmt.Errorf("prepare temporary sign-in page: %w", err)
	}
	command := exec.Command(executable, ephemeralLoginArgs(profile, location)...)
	if err := command.Start(); err != nil {
		return storageState{}, fmt.Errorf("open uncontrolled temporary browser: %w", err)
	}
	done := make(chan error, 1)
	go func() { done <- command.Wait() }()
	inputDone := make(chan error, 1)
	go func() {
		_, readErr := reader.ReadString('\n')
		inputDone <- readErr
	}()
	select {
	case <-ctx.Done():
		_ = command.Process.Kill()
		<-done
		return storageState{}, fmt.Errorf("login timed out: %w", ctx.Err())
	case <-done:
	case readErr := <-inputDone:
		if readErr != nil {
			_ = command.Process.Kill()
			<-done
			return storageState{}, fmt.Errorf("wait for login confirmation: %w", readErr)
		}
		_ = command.Process.Signal(os.Interrupt)
		select {
		case <-done:
		case <-time.After(5 * time.Second):
			_ = command.Process.Kill()
			<-done
		}
	}
	return captureBrowserSession(ctx, executable, profile)
}

func isAuthenticatedDDBLocation(location string, signedIn bool) bool {
	if !signedIn {
		return false
	}
	if !isDDBLocation(location) {
		return false
	}
	parsed, _ := url.Parse(location)
	path := strings.ToLower(parsed.Path)
	return path != "/login" && !strings.HasPrefix(path, "/login/") &&
		path != "/sign-in" && !strings.HasPrefix(path, "/sign-in/")
}

func isDDBLocation(location string) bool {
	parsed, err := url.Parse(location)
	if err != nil || parsed.Scheme != "https" || (parsed.Hostname() != "www.dndbeyond.com" && parsed.Hostname() != "dndbeyond.com") {
		return false
	}
	return true
}
