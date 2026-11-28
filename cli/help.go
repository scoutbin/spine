package cli

import (
	"errors"
	"fmt"
	"io"
	"strconv"
	"strings"
)

// helpCommand is the built-in "help [command]" command. It is selectable like
// any other command but is not listed in Root.Commands.
var helpCommand = &Command{
	Name:    "help",
	Summary: "Show help for the program or a command",
	Args:    []Arg{{Name: "command", Help: "Command to show help for"}},
}

// HelpTarget reports which command's help ctx asks for: --help/-h on any
// command, or "help [command]". ok is false when no help was requested.
// "help <unknown>" is a UsageError.
func (r *Root) HelpTarget(ctx *Context) (target *Command, ok bool, err error) {
	if ctx.Bool(helpFlag.Name) {
		return ctx.Command, true, nil
	}
	if ctx.Command != helpCommand {
		return nil, false, nil
	}
	name := ctx.Arg("command")
	if name == "" {
		return &r.Command, true, nil
	}
	target = r.find(name)
	if target == nil {
		return nil, false, usageErr(UnknownCommand, "unknown command %q", name)
	}
	return target, true, nil
}

// HelpText renders help for cmd (the root or one of its commands) from the
// definitions alone.
func (r *Root) HelpText(cmd *Command) string {
	var b strings.Builder
	if cmd.Summary != "" {
		fmt.Fprintf(&b, "%s\n\n", cmd.Summary)
	}
	fmt.Fprintf(&b, "Usage:\n  %s\n", r.usage(cmd))

	isRoot := cmd == &r.Command
	local := cmd.Flags
	var commands []section
	if isRoot {
		local = r.Flags
		commands = r.commandSections()
	}
	var args [][2]string
	for _, a := range cmd.Args {
		args = append(args, [2]string{argLabel(a), a.Help})
	}

	width := 0
	for _, sec := range commands {
		width = max(width, rowWidth(sec.rows))
	}
	for _, sec := range commands {
		writeRows(&b, sec.title, sec.rows, width)
	}
	writeSection(&b, "Arguments", args)
	writeSection(&b, "Flags", flagRows(local))
	writeSection(&b, "Global flags", flagRows(r.GlobalFlags()))
	if isRoot {
		fmt.Fprintf(&b, "\nRun '%s help <command>' for more information on a command.\n", r.Name)
	}
	return b.String()
}

// Execute parses args, prints help to stdout or usage errors to stderr, and
// otherwise runs the selected command (a command without Run shows its help).
// It returns the process exit code: 0 on success, the code of an *ExitError
// returned by the command, or 2 on any other error.
func (r *Root) Execute(args []string, lookupEnv func(string) (string, bool), stdout, stderr io.Writer) int {
	ctx, err := r.Parse(args, lookupEnv)
	if err != nil {
		return r.fail(stderr, args, err)
	}
	target, ok, err := r.HelpTarget(ctx)
	if err != nil {
		return r.fail(stderr, args, err)
	}
	if !ok && ctx.Command.Run == nil {
		target, ok = ctx.Command, true
	}
	if ok {
		fmt.Fprint(stdout, r.HelpText(target))
		return 0
	}
	if err := ctx.Command.Run(ctx); err != nil {
		return r.fail(stderr, args, err)
	}
	return 0
}

func (r *Root) fail(stderr io.Writer, args []string, err error) int {
	var exit *ExitError
	if errors.As(err, &exit) {
		return exit.Code
	}
	var usage *UsageError
	isUsage := errors.As(err, &usage)
	if isUsage && r.OnUsageError != nil {
		r.OnUsageError(usage, hasJSONFlag(args))
		return 2
	}
	fmt.Fprintf(stderr, "error: %s\n", err)
	if isUsage {
		fmt.Fprintf(stderr, "Run '%s help' for usage.\n", r.Name)
	}
	return 2
}

// hasJSONFlag scans raw args for --json (or --json=<true value>) before any
// "--". It ignores the parse state, so a flag value spelled --json is also
// seen; that only matters for a failing command line.
func hasJSONFlag(args []string) bool {
	found := false
	for _, tok := range args {
		if tok == "--" {
			break
		}
		if tok == "--json" {
			found = true
		} else if v, ok := strings.CutPrefix(tok, "--json="); ok {
			b, err := strconv.ParseBool(v)
			found = err == nil && b
		}
	}
	return found
}

func (r *Root) usage(cmd *Command) string {
	isRoot := cmd == &r.Command
	if isRoot && len(cmd.Args) == 0 {
		return r.Name + " [command] [flags]"
	}
	parts := []string{r.Name}
	if !isRoot {
		parts = append(parts, cmd.Name)
	}
	parts = append(parts, "[flags]")
	for _, a := range cmd.Args {
		parts = append(parts, argLabel(a))
	}
	line := strings.Join(parts, " ")
	if isRoot {
		line += "\n  " + r.Name + " <command> [flags]"
	}
	return line
}

func argLabel(a Arg) string {
	name := a.Name
	if a.Variadic {
		name += "..."
	}
	if a.Required {
		return "<" + name + ">"
	}
	return "[" + name + "]"
}

func flagRows(flags []Flag) [][2]string {
	rows := make([][2]string, 0, len(flags))
	for _, f := range flags {
		label := "    --" + f.Name
		if f.Short != "" {
			label = "-" + f.Short + ", --" + f.Name
		}
		switch f.Kind {
		case KindString:
			label += " <value>"
		case KindStrings:
			label += " <value>..."
		}
		var notes []string
		if f.Kind == KindString && f.Default != "" {
			notes = append(notes, "default "+f.Default)
		}
		if f.Env != "" {
			notes = append(notes, "env "+f.Env)
		}
		help := f.Help
		if len(notes) > 0 {
			help += " (" + strings.Join(notes, ", ") + ")"
		}
		rows = append(rows, [2]string{label, help})
	}
	return rows
}

// writeSection writes an aligned two-column section, skipping empty ones.
type section struct {
	title string
	rows  [][2]string
}

// commandSections groups the root's commands for help: ungrouped commands
// first, then each group in order of first appearance. The help command
// joins the last section, next to the built-in commands that groups hold.
func (r *Root) commandSections() []section {
	sections := []section{{title: "Commands"}}
	index := map[string]int{"": 0}
	for _, c := range r.Commands {
		i, ok := index[c.Group]
		if !ok {
			i = len(sections)
			index[c.Group] = i
			sections = append(sections, section{title: c.Group})
		}
		sections[i].rows = append(sections[i].rows, [2]string{c.Name, c.Summary})
	}
	last := &sections[len(sections)-1]
	last.rows = append(last.rows, [2]string{helpCommand.Name, helpCommand.Summary})
	return sections
}

func rowWidth(rows [][2]string) int {
	width := 0
	for _, row := range rows {
		width = max(width, len(row[0]))
	}
	return width
}

func writeSection(b *strings.Builder, title string, rows [][2]string) {
	writeRows(b, title, rows, rowWidth(rows))
}

// writeRows writes a titled two-column section with the first column padded
// to width.
func writeRows(b *strings.Builder, title string, rows [][2]string, width int) {
	if len(rows) == 0 {
		return
	}
	fmt.Fprintf(b, "\n%s:\n", title)
	for _, row := range rows {
		line := "  " + row[0]
		if row[1] != "" {
			line += strings.Repeat(" ", width-len(row[0])) + "  " + row[1]
		}
		b.WriteString(line + "\n")
	}
}
