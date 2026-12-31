//go:build desktop

package main

import (
	"bufio"
	"context"
	"fmt"
	"io"
	"net"
	"os"
	"path/filepath"
	"time"
)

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
	state, err := loginInEphemeralBrowser(ctx, browserCandidate{Path: executable}, bufio.NewReader(os.Stdin))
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
