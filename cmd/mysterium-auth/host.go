//go:build !desktop

package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"time"
)

type adminResult struct {
	OK            bool   `json:"ok"`
	Status        string `json:"status"`
	SchemaVersion int    `json:"schemaVersion"`
	HelperVersion string `json:"helperVersion,omitempty"`
	CreatedAt     string `json:"createdAt,omitempty"`
}

// The development helper is built under bin/ alongside the project's dist/.
// Resolve trusted code relative to the executable, never the caller's cwd.
func hostAdmin(command string, state []byte, live bool) (adminResult, error) {
	exe, err := os.Executable()
	if err != nil {
		return adminResult{}, err
	}
	script := filepath.Join(filepath.Dir(exe), "..", "dist", "session-admin.js")
	if _, err := os.Stat(script); err != nil {
		return adminResult{}, errors.New("host session manager missing; run make build")
	}
	ctx, cancel := context.WithTimeout(context.Background(), time.Minute)
	defer cancel()
	cmd := adminCommand(ctx, script, command, state, live)
	data, err := cmd.Output()
	if err != nil {
		return adminResult{}, errors.New("host session operation failed; check Node, Playwright and the host login")
	}
	var result adminResult
	if json.Unmarshal(data, &result) != nil || !result.OK {
		return adminResult{}, errors.New("invalid host session response")
	}
	return result, nil
}

func adminCommand(ctx context.Context, script, command string, state []byte, live bool) *exec.Cmd {
	args := []string{script, command}
	if live {
		args = append(args, "--live")
	}
	cmd := exec.CommandContext(ctx, "node", args...)
	cmd.Stdin = bytes.NewReader(state)
	// Diagnostic session overrides must never redirect an import or reset.
	for _, pair := range os.Environ() {
		key, _, _ := strings.Cut(pair, "=")
		if !strings.EqualFold(key, "MYSTERIUM_SESSION_PATH") && !strings.EqualFold(key, "MYSTERIUM_AUTH_HELPER_VERSION") {
			cmd.Env = append(cmd.Env, pair)
		}
	}
	cmd.Env = append(cmd.Env, "MYSTERIUM_AUTH_HELPER_VERSION="+version)
	return cmd
}
