//go:build !desktop

package main

import (
	"bufio"
	"context"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"os"
	"strings"
	"time"
)

type commonOptions struct {
	browserPath string
	timeout     time.Duration
	jsonOutput  bool
	force       bool
	ephemeral   bool
	live        bool
}

func flagsFor(name string, args []string) (*flag.FlagSet, commonOptions, error) {
	set := flag.NewFlagSet(name, flag.ContinueOnError)
	set.SetOutput(os.Stderr)
	options := commonOptions{}
	set.StringVar(&options.browserPath, "browser-path", "", "absolute path to a Chromium-compatible browser executable")
	set.DurationVar(&options.timeout, "timeout", 5*time.Minute, "interactive login timeout")
	set.BoolVar(&options.jsonOutput, "json", false, "emit machine-readable JSON")
	set.BoolVar(&options.force, "force", false, "skip destructive confirmation")
	set.BoolVar(&options.ephemeral, "ephemeral", false, "skip existing-browser reuse and launch a temporary profile")
	set.BoolVar(&options.live, "live", false, "perform a bounded read-only D&D Beyond authentication check")
	if err := set.Parse(args); err != nil {
		return nil, options, err
	}
	if set.NArg() != 0 {
		return nil, options, fmt.Errorf("unexpected arguments: %s", strings.Join(set.Args(), " "))
	}
	return set, options, nil
}

func printJSON(value any) error {
	encoder := json.NewEncoder(os.Stdout)
	encoder.SetIndent("", "  ")
	return encoder.Encode(value)
}

func confirm(reader *bufio.Reader, message string, force bool) bool {
	if force {
		return true
	}
	fmt.Fprintf(os.Stderr, "%s [y/N] ", message)
	answer, _ := reader.ReadString('\n')
	answer = strings.ToLower(strings.TrimSpace(answer))
	return answer == "y" || answer == "yes"
}

func runLogin(options commonOptions) error {
	if _, err := hostAdmin("status", nil, false); err != nil {
		return err
	}
	browsers, err := discoverBrowsers(options.browserPath)
	if err != nil {
		return err
	}
	ctx, cancel := context.WithTimeout(context.Background(), options.timeout)
	defer cancel()
	candidate, err := selectCapableBrowser(ctx, browsers)
	if err != nil {
		return err
	}
	fmt.Fprintf(os.Stderr, "Using %s at %s\n", candidate.Name, candidate.Path)
	state, mode, err := loginWithFallback(ctx, candidate, options.ephemeral, bufio.NewReader(os.Stdin))
	if err != nil {
		return err
	}
	data, err := state.marshal()
	if err != nil {
		return err
	}
	result, err := hostAdmin("import", data, true)
	if err != nil {
		return err
	}
	if options.jsonOutput {
		return printJSON(map[string]any{"ok": true, "status": result.Status, "browserMode": mode, "schemaVersion": result.SchemaVersion})
	}
	fmt.Println("D&D Beyond authentication verified and saved for the local host server.")
	return nil
}

func reportSession(command string, live bool, jsonOutput bool) error {
	result, err := hostAdmin(command, nil, live)
	if err != nil {
		return err
	}
	if jsonOutput {
		return printJSON(result)
	}
	fmt.Printf("Host session: %s\n", result.Status)
	return nil
}

func printHelp(writer io.Writer) {
	fmt.Fprintln(writer, `Usage: mysterium-auth <command> [options]

Commands:
  login          Authenticate in a host Chromium browser and import the session
  validate       Validate host session metadata and state (optionally --live)
  info           Report host session status
  reset          Remove the host session only, leaving the desktop app alone
  version        Print the helper version
  help           Show this help

Run "mysterium-auth <command> --help" for command options.`)
}

func usage() {
	printHelp(os.Stderr)
}

func run(args []string) error {
	if len(args) == 0 {
		usage()
		return errors.New("a command is required")
	}
	command := args[0]
	if command == "help" || command == "--help" || command == "-h" {
		if len(args) != 1 {
			return errors.New("help does not accept arguments")
		}
		printHelp(os.Stdout)
		return nil
	}
	if command == "version" {
		fmt.Printf("mysterium-auth %s\n", version)
		return nil
	}
	_, options, err := flagsFor(command, args[1:])
	if err != nil {
		if errors.Is(err, flag.ErrHelp) {
			return nil
		}
		return err
	}
	switch command {
	case "login":
		return runLogin(options)
	case "validate":
		return reportSession("validate", options.live, options.jsonOutput)
	case "info":
		return reportSession("status", false, options.jsonOutput)
	case "reset":
		reader := bufio.NewReader(os.Stdin)
		if !confirm(reader, "Delete saved D&D Beyond authentication from the host server?", options.force) {
			return errors.New("reset cancelled")
		}
		return reportSession("reset", false, options.jsonOutput)
	default:
		usage()
		return fmt.Errorf("unknown command %q", command)
	}
}

func main() {
	if err := run(os.Args[1:]); err != nil {
		for _, argument := range os.Args[1:] {
			if argument == "--json" {
				_ = printJSON(map[string]any{"ok": false, "status": "error", "error": err.Error()})
				os.Exit(1)
			}
		}
		fmt.Fprintf(os.Stderr, "mysterium-auth: %s\n", err)
		os.Exit(1)
	}
}
