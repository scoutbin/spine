// Package devcmd implements the handlers of the spine dev CLI, which tools run
// as "go tool spine". Results go to stdout as key=value lines, except for notes,
// which prints the raw text of a changelog section. Errors go to stderr with
// exit code 2.
package devcmd

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"maps"
	"os"
	"path/filepath"
	"runtime"
	"runtime/debug"
	"slices"
	"strings"
	"time"

	"github.com/scoutbin/spine/cli"
	"github.com/scoutbin/spine/internal/changelog"
	"github.com/scoutbin/spine/internal/dist"
	"github.com/scoutbin/spine/internal/manifest"
	"github.com/scoutbin/spine/internal/release"
	"github.com/scoutbin/spine/internal/render"
)

// Contract is the version of the dev CLI outputs and the spine.json schema that
// the reusable workflows depend on. Raise it on any incompatible change to
// either; each workflow hardcodes the value it expects.
const Contract = 3

const changelogFile = "CHANGELOG.md"

// Run executes args (without the program name) and returns the exit code.
func Run(args []string, stdout, stderr io.Writer) int {
	root := &cli.Root{
		Command:  cli.Command{Name: "spine", Summary: "Development tool for projects built on spine"},
		Globals:  []cli.Flag{{Name: "manifest", Kind: cli.KindString, Default: "spine.json", Help: "Path to the manifest"}},
		Commands: []*cli.Command{manifestCommand(stdout), classifyCommand(stdout), distCommand(), genCommand(), packageCommand(), distTagsCommand(stdout), changeCommand(stdout), notesCommand(stdout)},
	}
	return root.Execute(args, nil, stdout, stderr)
}

func manifestCommand(stdout io.Writer) *cli.Command {
	return &cli.Command{
		Name:    "manifest",
		Summary: "Print the contract number and the manifest values as key=value lines",
		Run: func(ctx *cli.Context) error {
			tool, err := loadTool(ctx)
			if err != nil {
				return err
			}
			return printPairs(stdout,
				"contract", fmt.Sprint(Contract),
				"name", tool.Name,
				"homebrew", enabled(tool.Channels.Homebrew.Tap),
				"homebrew_tap", tool.Channels.Homebrew.Tap,
				"homebrew_formula", tool.HomebrewFormula(),
				"npm", enabled(tool.Channels.Npm.Package),
				"npm_package", tool.Channels.Npm.Package,
				"chocolatey", enabled(tool.Channels.Chocolatey.ID),
				"chocolatey_id", tool.Channels.Chocolatey.ID,
				"action", fmt.Sprint(tool.Channels.Action),
			)
		},
	}
}

func classifyCommand(stdout io.Writer) *cli.Command {
	return &cli.Command{
		Name:    "classify",
		Summary: "Validate a pushed release tag and print its track as key=value lines",
		Args:    []cli.Arg{{Name: "tag", Required: true, Help: "Release tag such as v1.2.3 or v1.2.3-rc.1"}},
		Run: func(ctx *cli.Context) error {
			track, err := release.ValidatePushedTag(ctx.Arg("tag"))
			if err != nil {
				return err
			}
			return printPairs(stdout,
				"track", string(track),
				"prerelease", fmt.Sprint(track.Prerelease()),
				"dist_tag", track.DistTag(),
			)
		},
	}
}

func distCommand() *cli.Command {
	return &cli.Command{
		Name:    "dist",
		Summary: "Build the release archives and checksums.txt for every target",
		Flags: []cli.Flag{
			{Name: "version", Kind: cli.KindString, Help: "Release version with a leading v, such as v1.2.3 or v0.0.0-ci"},
			{Name: "package", Kind: cli.KindString, Default: ".", Help: "Main package to build"},
			{Name: "out", Kind: cli.KindString, Default: "dist", Help: "Directory to write the artifacts to"},
		},
		Run: func(ctx *cli.Context) error {
			tool, err := loadTool(ctx)
			if err != nil {
				return err
			}
			return dist.Build(dist.Options{
				Tool:    tool,
				Version: ctx.String("version"),
				Package: ctx.String("package"),
				OutDir:  ctx.String("out"),
			})
		},
	}
}

func genCommand() *cli.Command {
	return &cli.Command{
		Name:    "gen",
		Summary: "Write the generated files of the tool: install.sh, install.ps1 and, if the action channel is enabled, action.yml",
		Flags: []cli.Flag{
			{Name: "check", Kind: cli.KindBool, Help: "Fail if a file differs from what would be generated, and write nothing"},
			{Name: "out", Kind: cli.KindString, Default: ".", Help: "Repository root to write the files to"},
		},
		Run: func(ctx *cli.Context) error {
			tool, err := loadTool(ctx)
			if err != nil {
				return err
			}
			files, err := render.Files(tool, spineVersion())
			if err != nil {
				return err
			}
			if ctx.Bool("check") {
				return checkFiles(ctx.String("out"), files, render.Disabled(tool))
			}
			return writeFiles(ctx.String("out"), files)
		},
	}
}

// packagers renders the package of each channel that has a release-time package.
var packagers = map[string]func(manifest.Tool, render.Release) ([]render.File, error){
	"chocolatey": render.Chocolatey,
	"homebrew":   render.Homebrew,
	"npm":        render.Npm,
}

// packageDocs lists the files of the tool repository, relative to the working
// directory, that the package of a channel carries. Registries show them on the
// package page.
var packageDocs = map[string][]string{
	"npm": {"README.md", "LICENSE"},
}

func packageCommand() *cli.Command {
	channels := strings.Join(slices.Sorted(maps.Keys(packagers)), ", ")
	return &cli.Command{
		Name:    "package",
		Summary: "Render the package of a channel for a release into <out>/<channel>/",
		Args:    []cli.Arg{{Name: "channel", Required: true, Help: "Channel to render: " + channels}},
		Flags: []cli.Flag{
			{Name: "tag", Kind: cli.KindString, Help: "Release tag such as v1.2.3"},
			{Name: "dist", Kind: cli.KindString, Default: "dist", Help: "Directory holding the checksums.txt written by dist"},
			{Name: "out", Kind: cli.KindString, Default: "dist/packages", Help: "Directory to write the package directory to"},
			{Name: "base-url", Kind: cli.KindString, Help: "Download the release archives from this directory URL instead of GitHub (tests only). The directory is flat and holds the assets of a single tag"},
		},
		Run: func(ctx *cli.Context) error {
			channel := ctx.Arg("channel")
			renderPackage, ok := packagers[channel]
			if !ok {
				return fmt.Errorf("unknown channel %q: want one of %s", channel, channels)
			}
			if ctx.String("tag") == "" {
				return errors.New("--tag is required")
			}
			tool, err := loadTool(ctx)
			if err != nil {
				return err
			}
			checksums, err := os.ReadFile(filepath.Join(ctx.String("dist"), manifest.ChecksumsFile))
			if err != nil {
				return err
			}
			files, err := renderPackage(tool, render.Release{
				Tag:       ctx.String("tag"),
				Checksums: checksums,
				BaseURL:   ctx.String("base-url"),
				Generator: spineVersion(),
			})
			if err != nil {
				return err
			}
			for _, name := range packageDocs[channel] {
				content, err := os.ReadFile(name)
				if err != nil {
					return err
				}
				files = append(files, render.File{Path: name, Mode: 0o644, Content: content})
			}
			return writeFiles(filepath.Join(ctx.String("out"), channel), files)
		},
	}
}

func distTagsCommand(stdout io.Writer) *cli.Command {
	return &cli.Command{
		Name:    "dist-tags",
		Summary: "Print the npm dist-tag moves after a publish as <dist-tag>=<version> lines, one per move",
		Args:    []cli.Arg{{Name: "tag", Required: true, Help: "Release tag that was just published, such as v1.2.3 or v1.2.3-rc.1"}},
		Flags: []cli.Flag{
			{Name: "versions", Kind: cli.KindString, Help: "Published versions as a JSON array, as printed by npm view <package> versions --json"},
			{Name: "dist-tags", Kind: cli.KindString, Help: "Current dist-tags as a JSON object, as printed by npm view <package> dist-tags --json"},
		},
		Run: func(ctx *cli.Context) error {
			if _, err := release.ValidatePushedTag(ctx.Arg("tag")); err != nil {
				return err
			}
			var versions []string
			if err := json.Unmarshal([]byte(ctx.String("versions")), &versions); err != nil {
				// npm prints a bare string when a package has exactly one version.
				var only string
				if json.Unmarshal([]byte(ctx.String("versions")), &only) != nil {
					return fmt.Errorf("--versions must be a JSON array of versions: %w", err)
				}
				versions = []string{only}
			}
			var distTags map[string]string
			if err := json.Unmarshal([]byte(ctx.String("dist-tags")), &distTags); err != nil {
				return fmt.Errorf("--dist-tags must be a JSON object of dist-tags: %w", err)
			}
			// The registry can lag behind the publish that just finished.
			changes := release.DistTagChanges(append(versions, ctx.Arg("tag")), distTags)
			var kv []string
			for _, c := range changes {
				kv = append(kv, c.Tag, c.Version)
			}
			return printPairs(stdout, kv...)
		},
	}
}

// preTracks are the values of the change command's --pre flag.
var preTracks = map[string]release.Track{"alpha": release.Alpha, "beta": release.Beta, "rc": release.RC}

func changeCommand(stdout io.Writer) *cli.Command {
	return &cli.Command{
		Name:    "change",
		Summary: "Add a CHANGELOG.md section for the next release, commit it as \"release <tag>\", tag the commit and print the tag, base, commit count and push command as key=value lines. Nothing is fetched or pushed",
		Args: []cli.Arg{
			{Name: "bump", Required: true, Help: "Part of the last stable version to raise: major, minor or patch. A prerelease of that version is promoted to stable by the same bump"},
			{Name: "message", Required: true, Help: "Text for the top of the section; it must not be empty or have a line starting with \"## \", and must not start with -"},
		},
		Flags: []cli.Flag{
			{Name: "pre", Kind: cli.KindString, Help: "Release a prerelease of the bumped version: alpha, beta or rc"},
		},
		Run: func(ctx *cli.Context) error {
			track := release.Stable
			if pre := ctx.String("pre"); pre != "" {
				var ok bool
				if track, ok = preTracks[pre]; !ok {
					return fmt.Errorf("invalid --pre %q: want alpha, beta or rc", pre)
				}
			}
			branch, err := changelog.Branch()
			if err != nil {
				return err
			}
			if branch == "" {
				return errors.New("HEAD is not on a branch: check one out first")
			}
			clean, err := changelog.TrackedClean()
			if err != nil {
				return err
			}
			if !clean {
				return errors.New("tracked files have uncommitted changes: commit or stash them first")
			}
			tags, err := changelog.MergedTags()
			if err != nil {
				return err
			}
			tag, err := release.NextTag(tags, ctx.Arg("bump"), track)
			if err != nil {
				return err
			}
			exists, err := changelog.TagExists(tag)
			if err != nil {
				return err
			}
			if exists {
				return fmt.Errorf("tag %s already exists", tag)
			}
			base, _ := release.PreviousTag(tag, tags)
			var subjects []string
			if base != "" {
				if subjects, err = changelog.Subjects(base, changelogFile); err != nil {
					return err
				}
				if len(subjects) == 0 {
					return fmt.Errorf("no commits to list for %s since %s", tag, base)
				}
			}
			current, err := os.ReadFile(changelogFile)
			if err != nil && !os.IsNotExist(err) {
				return err
			}
			updated, err := changelog.Prepend(current, tag, time.Now().Format(time.DateOnly), ctx.Arg("message"), subjects)
			if err != nil {
				return err
			}
			if err := os.WriteFile(changelogFile, updated, 0o644); err != nil {
				return err
			}
			if err := changelog.Commit(changelogFile, "release "+tag); err != nil {
				return fmt.Errorf("%s is written and staged but not committed: %w", changelogFile, err)
			}
			if err := changelog.Tag(tag); err != nil {
				return fmt.Errorf("the release commit exists but %s is not tagged: %w", tag, err)
			}
			return printPairs(stdout,
				"tag", tag,
				"base", base,
				"commits", fmt.Sprint(len(subjects)),
				"push", "git push --atomic origin "+branch+" "+tag,
			)
		},
	}
}

func notesCommand(stdout io.Writer) *cli.Command {
	return &cli.Command{
		Name:    "notes",
		Summary: "Print the section of a release tag from CHANGELOG.md as the release notes",
		Args:    []cli.Arg{{Name: "tag", Required: true, Help: "Release tag such as v1.2.3 or v1.2.3-rc.1"}},
		Run: func(ctx *cli.Context) error {
			tag := ctx.Arg("tag")
			if _, err := release.ValidatePushedTag(tag); err != nil {
				return err
			}
			content, err := os.ReadFile(changelogFile)
			if os.IsNotExist(err) {
				return fmt.Errorf("%s not found: run go tool spine change", changelogFile)
			}
			if err != nil {
				return err
			}
			notes, ok := changelog.Section(content, tag)
			if !ok {
				return fmt.Errorf("%s has no section for %s: run go tool spine change", changelogFile, tag)
			}
			_, err = io.WriteString(stdout, notes+"\n")
			return err
		},
	}
}

func writeFiles(dir string, files []render.File) error {
	for _, f := range files {
		path := filepath.Join(dir, f.Path)
		if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
			return err
		}
		if err := os.WriteFile(path, f.Content, f.Mode); err != nil {
			return err
		}
		if err := os.Chmod(path, f.Mode); err != nil {
			return err
		}
	}
	return nil
}

func checkFiles(dir string, files []render.File, disabled []string) error {
	var stale []string
	for _, f := range files {
		path := filepath.Join(dir, f.Path)
		current, err := os.ReadFile(path)
		if err != nil && !os.IsNotExist(err) {
			return err
		}
		if err != nil || !bytes.Equal(current, f.Content) {
			stale = append(stale, f.Path)
			continue
		}
		info, err := os.Stat(path)
		if err != nil {
			return err
		}
		if runtime.GOOS != "windows" && info.Mode()&0o111 != f.Mode&0o111 {
			stale = append(stale, f.Path)
		}
	}
	var problems []string
	if len(stale) > 0 {
		problems = append(problems, fmt.Sprintf("out of date: %s; run go tool spine gen", strings.Join(stale, ", ")))
	}
	for _, path := range disabled {
		_, err := os.Stat(filepath.Join(dir, path))
		if err != nil && !os.IsNotExist(err) {
			return err
		}
		if err == nil {
			problems = append(problems, fmt.Sprintf("unexpected: %s (action channel disabled)", path))
		}
	}
	if len(problems) > 0 {
		return errors.New(strings.Join(problems, "; "))
	}
	return nil
}

// spineVersion is the version of the spine module this binary was built from,
// or "devel" for a build that is not from a released version.
func spineVersion() string {
	const module = "github.com/scoutbin/spine"
	info, ok := debug.ReadBuildInfo()
	if !ok {
		return "devel"
	}
	m := info.Main
	for _, dep := range info.Deps {
		if dep.Path == module {
			m = *dep
		}
	}
	if m.Path != module || m.Version == "" || m.Version == "(devel)" {
		return "devel"
	}
	return m.Version
}

func loadTool(ctx *cli.Context) (manifest.Tool, error) {
	data, err := os.ReadFile(ctx.String("manifest"))
	if err != nil {
		return manifest.Tool{}, err
	}
	return manifest.Load(data)
}

func enabled(value string) string { return fmt.Sprint(value != "") }

// printPairs writes alternating keys and values as one write, so a failure
// never leaves partial output.
func printPairs(w io.Writer, kv ...string) error {
	var b strings.Builder
	for i := 0; i < len(kv); i += 2 {
		b.WriteString(kv[i] + "=" + kv[i+1] + "\n")
	}
	_, err := io.WriteString(w, b.String())
	return err
}
