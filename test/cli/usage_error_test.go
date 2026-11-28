package cli_test

import (
	"bytes"
	"testing"

	"github.com/scoutbin/spine/cli"
)

func TestExecuteUsageErrorHook(t *testing.T) {
	testcases := []struct {
		name       string
		args       []string
		hook       bool
		wantCode   int
		wantCalls  int
		wantJSON   bool
		wantKind   cli.ErrorKind
		wantStderr string
	}{
		{name: "json flag", args: []string{"--json", "--bogus"}, hook: true, wantCode: 2, wantCalls: 1, wantJSON: true, wantKind: cli.UnknownFlag},
		{name: "no json flag", args: []string{"--bogus"}, hook: true, wantCode: 2, wantCalls: 1, wantKind: cli.UnknownFlag},
		{name: "json after failing token", args: []string{"--bogus", "--json"}, hook: true, wantCode: 2, wantCalls: 1, wantJSON: true, wantKind: cli.UnknownFlag},
		{name: "json before missing value", args: []string{"upgrade", "--json", "--channel"}, hook: true, wantCode: 2, wantCalls: 1, wantJSON: true, wantKind: cli.MissingValue},
		{name: "json=true", args: []string{"nope", "--json=true"}, hook: true, wantCode: 2, wantCalls: 1, wantJSON: true, wantKind: cli.UnknownCommand},
		{name: "json=false", args: []string{"nope", "--json=false"}, hook: true, wantCode: 2, wantCalls: 1, wantKind: cli.UnknownCommand},
		{name: "json after double dash", args: []string{"--bogus", "--", "--json"}, hook: true, wantCode: 2, wantCalls: 1, wantKind: cli.UnknownFlag},
		{name: "unknown help target", args: []string{"help", "nope", "--json"}, hook: true, wantCode: 2, wantCalls: 1, wantJSON: true, wantKind: cli.UnknownCommand},
		{name: "success does not call hook", args: []string{"version"}, hook: true},
		{name: "help does not call hook", args: []string{"--help"}, hook: true},
		{name: "default path without hook", args: []string{"--json", "--bogus"}, wantCode: 2, wantStderr: "error: unknown flag --bogus\nRun 'app help' for usage.\n"},
	}
	for _, tc := range testcases {
		t.Run(tc.name, func(t *testing.T) {
			root := testRoot()
			root.Commands[0].Run = func(*cli.Context) error { return nil }
			var calls int
			var gotJSON bool
			var gotKind cli.ErrorKind
			if tc.hook {
				root.OnUsageError = func(err *cli.UsageError, json bool) {
					calls++
					gotJSON, gotKind = json, err.Kind
				}
			}
			var stdout, stderr bytes.Buffer

			code := root.Execute(tc.args, nil, &stdout, &stderr)

			if code != tc.wantCode {
				t.Errorf("code = %d, want %d", code, tc.wantCode)
			}
			if calls != tc.wantCalls || gotJSON != tc.wantJSON || gotKind != tc.wantKind {
				t.Errorf("hook calls=%d json=%v kind=%d, want calls=%d json=%v kind=%d", calls, gotJSON, gotKind, tc.wantCalls, tc.wantJSON, tc.wantKind)
			}
			if tc.hook && tc.wantCalls > 0 && stderr.Len() != 0 {
				t.Errorf("stderr = %q, want empty when the hook handles the error", stderr.String())
			}
			if tc.wantStderr != "" && stderr.String() != tc.wantStderr {
				t.Errorf("stderr = %q, want %q", stderr.String(), tc.wantStderr)
			}
		})
	}
}
