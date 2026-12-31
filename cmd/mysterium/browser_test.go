package main

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestDDBDomainMatching(t *testing.T) {
	for _, domain := range []string{"dndbeyond.com", ".dndbeyond.com", "character-service.dndbeyond.com"} {
		if !isDDBDomain(domain) {
			t.Fatalf("expected D&D Beyond domain: %s", domain)
		}
	}
	for _, domain := range []string{"example.com", "dndbeyond.com.example.com"} {
		if isDDBDomain(domain) {
			t.Fatalf("unexpected D&D Beyond domain: %s", domain)
		}
	}
}

func TestSyntheticLoginRedirectClassification(t *testing.T) {
	for _, location := range []string{
		"https://www.dndbeyond.com/login",
		"https://www.dndbeyond.com/sign-in?returnUrl=%2Fcharacters",
		"https://www.dndbeyond.com.evil.example/characters",
		"https://accounts.google.com/o/oauth2/auth",
	} {
		if isAuthenticatedDDBLocation(location, true) {
			t.Fatalf("login redirect was accepted: %s", location)
		}
	}
	if isAuthenticatedDDBLocation("https://www.dndbeyond.com/characters", false) {
		t.Fatal("signed-out page was accepted")
	}
	if !isAuthenticatedDDBLocation("https://www.dndbeyond.com/characters", true) {
		t.Fatal("authenticated D&D Beyond page was rejected")
	}
}

func TestTemporaryProfileCleanup(t *testing.T) {
	profile, cleanup, err := temporaryProfile("mysterium-cleanup-test-")
	if err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(profile, "marker"), []byte("synthetic"), 0o600); err != nil {
		t.Fatal(err)
	}
	cleanup()
	if _, err := os.Stat(profile); !os.IsNotExist(err) {
		t.Fatalf("temporary profile still exists: %v", err)
	}
}

func TestInteractiveLoginUsesOnlyTemporaryProfile(t *testing.T) {
	profile := t.TempDir()
	location, err := desktopStartPage(profile)
	if err != nil {
		t.Fatal(err)
	}
	args := ephemeralLoginArgs(profile, location)
	if args[0] != "--user-data-dir="+profile || args[len(args)-1] != location || !strings.HasPrefix(location, "file:") {
		t.Fatal("expected a local start page in an isolated profile")
	}
	for _, forbidden := range []string{"enable-automation", "remote-debugging", "headless"} {
		if strings.Contains(strings.Join(args, " "), forbidden) {
			t.Fatalf("interactive login contains %q", forbidden)
		}
	}
}
