//go:build desktop

package main

import (
	"bufio"
	"context"
	"fmt"
	"io"
	"net"
	"net/url"
	"os"
	"path/filepath"
	"time"
)

// Let Chrome finish its first local page before requesting the login site.
// The page contains no scripts, credentials or callbacks. Its only automatic
// navigation runs once, so a slow sign-in or MFA form is never reloaded.
func desktopStartPage(profile string) (string, error) {
	const html = `<!doctype html>
<html lang="en"><meta charset="utf-8">
<meta name="referrer" content="no-referrer">
<meta http-equiv="refresh" content="1;url=` + ddbLoginURL + `">
<title>Sign in with Mysterium</title>
<style>
body{color:#fff6da;background:#201639;font:17px/1.55 system-ui;margin:18vh auto;max-width:30em;padding:1em}
h1{font: bold 2em Georgia} a{color:#dabfff}
</style>
<h1>Opening D&amp;D Beyond…</h1>
<p>If the sign-in page doesn’t open, <a href="` + ddbLoginURL + `">continue to D&amp;D Beyond</a>.</p>
<p>After signing in, keep this window open and choose <strong>Finish Sign-In</strong> in Mysterium.</p>
</html>`
	path := filepath.Join(profile, "mysterium-start.html")
	if err := os.WriteFile(path, []byte(html), 0o600); err != nil {
		return "", err
	}
	return (&url.URL{Scheme: "file", Path: filepath.ToSlash(path)}).String(), nil
}

// Authentication is a private child operation. Never put browser state on the
// MCP streams, in arguments, in the environment or in a temporary export file.
func desktopLogin(executable string) error {
	output := os.NewFile(3, "companion")
	if output == nil {
		return fmt.Errorf("missing companion pipe")
	}
	defer output.Close()
	info, err := output.Stat()
	if err != nil || info.Mode()&os.ModeSocket == 0 {
		return fmt.Errorf("invalid companion pipe")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Minute)
	defer cancel()
	state, err := loginWithTemporaryProfile(ctx, browserCandidate{Path: executable}, bufio.NewReader(os.Stdin), desktopStartPage)
	if err != nil {
		return err
	}
	data, err := state.marshal()
	if err != nil {
		return err
	}
	_, err = output.Write(data)
	return err
}

// A small relay lets stdio clients share the daemon without starting Node or
// Playwright per connection. Either end closing must terminate the relay.
func relay() error {
	home, err := os.UserHomeDir()
	if err != nil {
		return err
	}
	socket, err := net.DialTimeout("unix", filepath.Join(home, ".config", "mysterium", "desktop", "mcp.sock"), 3*time.Second)
	if err != nil {
		return err
	}
	defer socket.Close()
	done := make(chan error, 2)
	go func() { _, err := io.Copy(socket, os.Stdin); done <- err }()
	go func() { _, err := io.Copy(os.Stdout, socket); done <- err }()
	return <-done
}

func main() {
	if len(os.Args) == 3 && os.Args[1] == "--login" {
		if desktopLogin(os.Args[2]) != nil {
			fmt.Fprintln(os.Stderr, "Mysterium sign-in failed.")
			os.Exit(1)
		}
		return
	}
	if len(os.Args) != 1 || relay() != nil {
		fmt.Fprintln(os.Stderr, "Open Mysterium and reconnect your AI app.")
		os.Exit(1)
	}
}
