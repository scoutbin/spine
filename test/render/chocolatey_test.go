package render_test

import (
	"cmp"
	"encoding/xml"
	"maps"
	"os"
	"slices"
	"strings"
	"testing"

	"github.com/scoutbin/spine/internal/manifest"
	"github.com/scoutbin/spine/internal/render"
	"github.com/scoutbin/spine/test/testutil"
)

const (
	nuspecPath    = "scoutbin-demo.nuspec"
	installPs1    = "tools/chocolateyinstall.ps1"
	nuspecGolden  = "testdata/chocolatey/scoutbin-demo.nuspec.golden"
	installGolden = "testdata/chocolatey/chocolateyinstall.ps1.golden"
)

func chocolateyOf(t *testing.T, tool manifest.Tool, r render.Release) map[string]string {
	t.Helper()
	files, err := render.Chocolatey(tool, r)
	if err != nil {
		t.Fatal(err)
	}
	out := map[string]string{}
	for _, f := range files {
		if f.Mode != 0o644 {
			t.Errorf("%s has mode %v, want 0644", f.Path, f.Mode)
		}
		out[f.Path] = string(f.Content)
	}
	if len(out) != 2 || out[nuspecPath] == "" || out[installPs1] == "" {
		t.Fatalf("files = %v, want %s and %s", slices.Sorted(maps.Keys(out)), nuspecPath, installPs1)
	}
	return out
}

type nuspec struct {
	Metadata struct {
		ID          string `xml:"id"`
		Version     string `xml:"version"`
		Summary     string `xml:"summary"`
		Description string `xml:"description"`
	} `xml:"metadata"`
}

func parseNuspec(t *testing.T, content string) nuspec {
	t.Helper()
	var n nuspec
	if err := xml.Unmarshal([]byte(content), &n); err != nil {
		t.Fatalf("nuspec is not well-formed XML: %v", err)
	}
	return n
}

func TestChocolateyGolden(t *testing.T) {
	files := chocolateyOf(t, testutil.Tool(), stableRelease())
	for _, tc := range []struct{ path, golden string }{
		{path: nuspecPath, golden: nuspecGolden},
		{path: installPs1, golden: installGolden},
	} {
		t.Run(tc.path, func(t *testing.T) {
			got := files[tc.path]
			if *update {
				if err := os.WriteFile(tc.golden, []byte(got), 0o644); err != nil {
					t.Fatal(err)
				}
			}
			want, err := os.ReadFile(tc.golden)
			if err != nil {
				t.Fatal(err)
			}
			if got != string(want) {
				t.Errorf("%s differs from %s; run go test ./test/render -update and review the diff", tc.path, tc.golden)
			}
		})
	}
	n := parseNuspec(t, files[nuspecPath])
	if n.Metadata.ID != "scoutbin-demo" || n.Metadata.Version != "1.2.3" {
		t.Errorf("nuspec id and version = %q %q, want scoutbin-demo 1.2.3", n.Metadata.ID, n.Metadata.Version)
	}
}

func TestChocolateyNuspecEscaping(t *testing.T) {
	testcases := []struct {
		name  string
		value string
		want  string // the text an XML parser reads back
	}{
		{name: "plain", value: "Demonstrate the spine", want: "Demonstrate the spine"},
		{name: "element breakout", value: "x</description><id>evil</id><description>", want: "x</description><id>evil</id><description>"},
		{name: "entity and quotes", value: `a & b "c" 'd'`, want: `a & b "c" 'd'`},
		{name: "comment and CDATA openers", value: "<!-- x --> <![CDATA[y]]>", want: "<!-- x --> <![CDATA[y]]>"},
		{name: "control character becomes U+FFFD", value: "x\x01y", want: "x�y"},
	}
	for _, tc := range testcases {
		t.Run(tc.name, func(t *testing.T) {
			tool := testutil.Tool()
			tool.Summary = tc.value
			n := parseNuspec(t, chocolateyOf(t, tool, stableRelease())[nuspecPath])
			if n.Metadata.ID != "scoutbin-demo" {
				t.Errorf("id = %q, want scoutbin-demo", n.Metadata.ID)
			}
			if n.Metadata.Summary != tc.want || n.Metadata.Description != tc.want {
				t.Errorf("summary, description = %q, %q, want %q", n.Metadata.Summary, n.Metadata.Description, tc.want)
			}
		})
	}
}

func TestChocolateyURLs(t *testing.T) {
	testcases := []struct {
		name    string
		baseURL string
		want    string // the PowerShell string content before "/<archive>"
	}{
		{name: "github release", want: "https://github.com/scoutbin/demo/releases/download/v1.2.3"},
		{name: "base url replaces the release URL", baseURL: "http://127.0.0.1:8080/", want: "http://127.0.0.1:8080"},
		{name: "quotes are doubled", baseURL: "http://x/'; exit 1; '", want: "http://x/''; exit 1; ''"},
		{name: "typographic quotes are doubled", baseURL: "http://x/‘’‚‛", want: "http://x/‘‘’’‚‚‛‛"},
	}
	for _, tc := range testcases {
		t.Run(tc.name, func(t *testing.T) {
			r := stableRelease()
			r.BaseURL = tc.baseURL
			script := chocolateyOf(t, testutil.Tool(), r)[installPs1]
			for _, arch := range []string{"arm64", "amd64"} {
				line := "    $url = '" + tc.want + "/demo_1.2.3_windows_" + arch + ".zip'"
				if !slices.Contains(strings.Split(script, "\n"), line) {
					t.Errorf("install script has no line %q", line)
				}
			}
		})
	}
}

func TestChocolateyAlias(t *testing.T) {
	testcases := []struct {
		name  string
		alias string
		want  bool
	}{
		{name: "with alias", alias: "dm", want: true},
		{name: "without alias", want: false},
	}
	line := "Copy-Item -Path (Join-Path $toolsDir 'demo.exe') -Destination (Join-Path $toolsDir 'dm.exe') -Force"
	for _, tc := range testcases {
		t.Run(tc.name, func(t *testing.T) {
			tool := testutil.Tool()
			tool.Alias = tc.alias
			script := chocolateyOf(t, tool, stableRelease())[installPs1]
			if got := slices.Contains(strings.Split(script, "\n"), line); got != tc.want {
				t.Errorf("install script has the alias copy = %v, want %v", got, tc.want)
			}
		})
	}
}

func TestChocolateyRejections(t *testing.T) {
	testcases := []struct {
		name      string
		tag       string
		checksums string // the checksums of v1.2.3 when empty
		disabled  bool
		wantErr   string
	}{
		{name: "rc", tag: "v1.2.3-rc.1", wantErr: "is a rc release: Chocolatey carries stable releases only"},
		{name: "unknown prerelease", tag: "v1.2.3-nightly.1", wantErr: "unknown prerelease"},
		{name: "tag without v", tag: "1.2.3", wantErr: "must start with v"},
		{name: "windows archive missing from the checksums", tag: "v1.2.3", checksums: testutil.ChecksumsWithout(testutil.Checksums("v1.2.3"), "demo_1.2.3_windows_arm64.zip"), wantErr: "no checksum listed for demo_1.2.3_windows_arm64.zip"},
		{name: "chocolatey channel disabled", tag: "v1.2.3", disabled: true, wantErr: "chocolatey channel is not enabled"},
	}
	for _, tc := range testcases {
		t.Run(tc.name, func(t *testing.T) {
			tool := testutil.Tool()
			if tc.disabled {
				tool.Channels.Chocolatey.ID = ""
			}
			files, err := render.Chocolatey(tool, render.Release{Tag: tc.tag, Checksums: []byte(cmp.Or(tc.checksums, testutil.Checksums("v1.2.3")))})
			if err == nil || !strings.Contains(err.Error(), tc.wantErr) {
				t.Errorf("error = %v, want it to contain %q", err, tc.wantErr)
			}
			if files != nil {
				t.Errorf("files = %v, want none", files)
			}
		})
	}
}
