//go:build !desktop

package main

import (
	"context"
	"io"
	"strings"
	"testing"
)

func TestHostAdminUsesPrivateInputAndIgnoresDiagnosticPath(t *testing.T) {
	t.Setenv("MYSTERIUM_SESSION_PATH", "unrelated-file")
	for _, action := range []string{"import", "validate", "status", "reset"} {
		cmd := adminCommand(context.Background(), "dist/session-admin.js", action, []byte("synthetic-state"), action == "import")
		data, err := io.ReadAll(cmd.Stdin)
		if err != nil || string(data) != "synthetic-state" {
			t.Fatal("missing stdin")
		}
		if strings.Contains(strings.Join(append(cmd.Args, cmd.Env...), " "), "synthetic-state") ||
			strings.Contains(strings.Join(cmd.Env, " "), "MYSTERIUM_SESSION_PATH=") {
			t.Fatal("unsafe session handling")
		}
		if (cmd.Args[len(cmd.Args)-1] == "--live") != (action == "import") {
			t.Fatal("unexpected live access")
		}
	}
}

func TestRejectRetiredVolumeCommands(t *testing.T) {
	for _, args := range [][]string{{"volume", "remove"}, {"login", "--image", "example"}, {"reset", "--volume", "example"}} {
		if run(args) == nil {
			t.Fatal("accepted retired option")
		}
	}
}
