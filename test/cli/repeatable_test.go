package cli_test

import (
	"errors"
	"reflect"
	"strings"
	"testing"

	"github.com/scoutbin/spine/cli"
)

func repeatableRoot() *cli.Root {
	return &cli.Root{
		Command: cli.Command{Name: "app"},
		Globals: []cli.Flag{{Name: "json", Kind: cli.KindBool}},
		Commands: []*cli.Command{{
			Name: "scan",
			Flags: []cli.Flag{
				{Name: "lang", Short: "l", Kind: cli.KindStrings, Help: "Language filter"},
				{Name: "out", Kind: cli.KindString},
			},
			Args: []cli.Arg{{Name: "path"}},
		}},
	}
}

func TestParseRepeatableFlag(t *testing.T) {
	testcases := []struct {
		name     string
		args     []string
		wantLang []string
		wantOut  string
		wantArgs []string
		wantErr  cli.ErrorKind
	}{
		{name: "zero", args: []string{"scan"}},
		{name: "one", args: []string{"scan", "--lang", "go"}, wantLang: []string{"go"}},
		{name: "many in order", args: []string{"scan", "--lang", "go", "--lang", "python", "--lang", "c"}, wantLang: []string{"go", "python", "c"}},
		{name: "equals form", args: []string{"scan", "--lang=go", "--lang=python"}, wantLang: []string{"go", "python"}},
		{name: "mixed forms", args: []string{"scan", "--lang=go", "--lang", "python"}, wantLang: []string{"go", "python"}},
		{name: "short form", args: []string{"scan", "-l", "go", "-l=python"}, wantLang: []string{"go", "python"}},
		{name: "empty equals value is kept", args: []string{"scan", "--lang="}, wantLang: []string{""}},
		{
			name:     "mixed with other flags and args",
			args:     []string{"scan", "--lang", "go", "--out", "x", "src", "--json", "--lang", "python"},
			wantLang: []string{"go", "python"}, wantOut: "x", wantArgs: []string{"src"},
		},
		{name: "missing value", args: []string{"scan", "--lang"}, wantErr: cli.MissingValue},
		{name: "value may not look like a flag", args: []string{"scan", "--lang", "--json"}, wantErr: cli.MissingValue},
	}
	for _, tc := range testcases {
		t.Run(tc.name, func(t *testing.T) {
			ctx, err := repeatableRoot().Parse(tc.args, nil)
			if tc.wantErr != 0 {
				var usage *cli.UsageError
				if !errors.As(err, &usage) || usage.Kind != tc.wantErr {
					t.Errorf("err = %v, want usage error kind %d", err, tc.wantErr)
				}
				return
			}
			if err != nil {
				t.Fatal(err)
			}
			if got := ctx.Strings("lang"); !reflect.DeepEqual(got, tc.wantLang) {
				t.Errorf("Strings(lang) = %q, want %q", got, tc.wantLang)
			}
			if got := ctx.String("out"); got != tc.wantOut {
				t.Errorf("String(out) = %q, want %q", got, tc.wantOut)
			}
			if got := ctx.Args(); !reflect.DeepEqual(got, tc.wantArgs) {
				t.Errorf("Args() = %q, want %q", got, tc.wantArgs)
			}
		})
	}
}

func TestStringsAccessorKinds(t *testing.T) {
	ctx, err := repeatableRoot().Parse([]string{"scan"}, nil)
	if err != nil {
		t.Fatal(err)
	}
	testcases := []struct {
		name string
		call func()
	}{
		{"String on repeatable", func() { _ = ctx.String("lang") }},
		{"Strings on string", func() { _ = ctx.Strings("out") }},
		{"Strings on unknown", func() { _ = ctx.Strings("nope") }},
	}
	for _, tc := range testcases {
		t.Run(tc.name, func(t *testing.T) {
			defer func() {
				if recover() == nil {
					t.Error("want panic")
				}
			}()
			tc.call()
		})
	}
}

func TestRepeatableFlagHelp(t *testing.T) {
	got := repeatableRoot().HelpText(repeatableRoot().Commands[0])
	for _, want := range []string{"-l, --lang <value>...  Language filter", "--out <value>\n"} {
		if !strings.Contains(got, want) {
			t.Errorf("help = %q, want substring %q", got, want)
		}
	}
}
