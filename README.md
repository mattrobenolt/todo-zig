# todo

[![CI](https://github.com/mattrobenolt/todo-zig/actions/workflows/ci.yml/badge.svg)](https://github.com/mattrobenolt/todo-zig/actions/workflows/ci.yml)

A local TODO CLI written in Zig 0.15. Items persist to a single line-based file.

## Build

Requires [Nix](https://nixos.org/) (flake support enabled). The devshell provides Zig 0.15.

```sh
nix develop
zig build
# binary at ./zig-out/bin/todo
```

Or run without entering the shell:

```sh
nix develop --command zig build
```

## Usage

```sh
todo add "buy milk"
todo add "walk the dog"
todo list
# 1. [ ] buy milk
# 2. [ ] walk the dog

todo done 1
todo list
# 1. [x] buy milk
# 2. [ ] walk the dog
```

### Commands

| Command | Description |
|---|---|
| `todo add "<text>"` | Append a new not-done item. Text must not contain newlines (`\n`) or carriage returns (`\r`). |
| `todo list` | Print all items, 1-based, with done/not-done markers. Read-only — does not modify the DB. |
| `todo done <n>` | Mark item `<n>` as done (idempotent). `<n>` must be a plain positive integer. |

Unknown commands, wrong argument counts, non-integer indices, or out-of-range indices exit non-zero with a message on stderr.

## DB file

Defaults to `./todo.db`. Override with the `TODO_DB` environment variable:

```sh
TODO_DB=~/.local/share/todo.db todo add "something"
```

`add` and `done` write the DB atomically (temp file + rename in the same directory). `list` is a read-only query and never touches the DB. A missing DB file is treated as an empty list.

### Format

One item per line: `<flag>\t<text>` where flag is `0` (not done) or `1` (done). Backslash, newline, and tab in stored text are escaped as `\\`, `\n`, and `\t` respectively, so arbitrary text round-trips safely. Both LF and CRLF line endings are accepted on read.

```
0	buy milk
1	walk the dog
```

## Development

```sh
nix develop        # enter devshell (Zig 0.15)
zig build          # compile
zig build test     # run unit tests
zig build fmt      # check formatting (exits non-zero if unformatted)
zig fmt .          # format in place
```

## License

MIT — see [LICENSE](LICENSE).
