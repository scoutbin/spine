package render

import (
	"bytes"
	"encoding/xml"
	"errors"
	"fmt"
	"strings"

	"github.com/scoutbin/spine/internal/manifest"
	"github.com/scoutbin/spine/internal/release"
)

type chocolateyData struct {
	manifest.Tool
	Generator                  string
	Tag, Version               string
	WindowsAmd64, WindowsArm64 asset
}

// Chocolatey renders the package sources of a stable release: the nuspec and
// the install script that downloads the Windows release archive and verifies it
// against its hash from r.Checksums. The community repository does not carry
// the SemVer 2 prerelease versions of the other tracks.
func Chocolatey(t manifest.Tool, r Release) ([]File, error) {
	if t.Channels.Chocolatey.ID == "" {
		return nil, errors.New("the chocolatey channel is not enabled in spine.json")
	}
	track, err := release.ValidatePushedTag(r.Tag)
	if err != nil {
		return nil, err
	}
	if track != release.Stable {
		return nil, fmt.Errorf("tag %q is a %s release: Chocolatey carries stable releases only", r.Tag, track)
	}

	d := chocolateyData{Tool: t, Generator: r.Generator, Tag: r.Tag, Version: strings.TrimPrefix(r.Tag, "v")}
	for _, p := range []struct {
		goarch string
		entry  *asset
	}{
		{"amd64", &d.WindowsAmd64},
		{"arm64", &d.WindowsArm64},
	} {
		name := t.ArchiveName(r.Tag, "windows", p.goarch)
		sum, err := release.LookupChecksum(r.Checksums, name)
		if err != nil {
			return nil, err
		}
		*p.entry = asset{URL: r.assetURL(t, name), SHA256: sum}
	}

	nuspec, err := execute("chocolatey.nuspec.tmpl", d)
	if err != nil {
		return nil, fmt.Errorf("render nuspec: %w", err)
	}
	install, err := execute("chocolateyinstall.ps1.tmpl", d)
	if err != nil {
		return nil, fmt.Errorf("render install script: %w", err)
	}
	return []File{
		{Path: t.Channels.Chocolatey.ID + ".nuspec", Mode: 0o644, Content: nuspec},
		{Path: "tools/chocolateyinstall.ps1", Mode: 0o644, Content: install},
	}, nil
}

// xmlText escapes s for XML character data and attribute values. Characters
// that XML 1.0 cannot represent become U+FFFD.
func xmlText(s string) (string, error) {
	var buf bytes.Buffer
	if err := xml.EscapeText(&buf, []byte(s)); err != nil {
		return "", err
	}
	return buf.String(), nil
}

// psQuote renders s as a single-quoted PowerShell string. PowerShell closes a
// single-quoted string on the ASCII quote and on the typographic single quotes,
// and reads a doubled quote character as one literal quote.
func psQuote(s string) string {
	var out strings.Builder
	out.WriteByte('\'')
	for _, r := range s {
		if strings.ContainsRune("'‘’‚‛", r) {
			out.WriteRune(r)
		}
		out.WriteRune(r)
	}
	out.WriteByte('\'')
	return out.String()
}
