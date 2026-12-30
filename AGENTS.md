# dotfiles

This file provides guidance to coding agents when working with code in this repository.

## What this is

A personal dotfiles repo (`~/.dotfiles`, GitHub `planet36`).  `install.bash` deploys it into a
target directory, normally `$HOME`, and is run *from* that target directory.  It copies the
files under `copy/` and symlinks the files under `link/`.  See `bash install.bash -h`.

Unless it is a dry run (`-n`), an install also runs `fc-cache` and byte-compiles
`~/.local/lib/python/` at all three optimization levels.  The script refuses to run from the
dotfiles directory or anywhere under it.

Before writing any prose, including code comments, commit messages, and chat replies, read
@COMMENT-STYLE.md and follow its rules.

## Layout

- `link/.local/src/Makefile` clones external repos (dwm, st, slstatus, PractRand, Castella, …)
  into `~/.local/src/` and builds the buildable ones.  None of them is this repo's own source.
- `other/generate-src/` holds source-file generators, and `other/build-local/` holds small C
  and C++ utilities and daemons.  Each has its own section below.
- `other/tests/` holds tests of some headers and scripts, each in a directory named after the
  header or script it tests.

## The environment coupling

`link/.config/bash/envvars.bash` ties the pieces together.  Install symlinks it to
`~/.config/bash/envvars.bash`, and much of the code here works only once it is installed and
sourced.

- `PYTHONPATH=$HOME/.local/lib/python` is how the scripts in `bin/` resolve their imports of
  the modules in `lib/python/`, which are symlinks into this repo.
- `CPPFLAGS` includes `-iquote $HOME/.local/include`, which is how C and C++ code elsewhere,
  notably `other/build-local`, finds the headers in `link/.local/include/`.
- `CFLAGS` and `CXXFLAGS` pin the latest `-std=gnu2y` and `-std=gnu++26` the installed GCC
  supports, plus a strict warning set.
- It also exports `CC=gcc` and `CXX=g++`.

Editing a module in `lib/python/` or a header in `include/` therefore changes behavior
everywhere it is consumed, but only on a machine where the dotfiles are installed.

The generated headers and modules under `link/.local/` come from `other/generate-src`.
Regenerate them there rather than editing the output by hand.

## Verifying changes

Most of the code has no tests, so each language has its own checks, run with globally
installed tools.  The Python and shell checks use no project config, so don't add one.
Suppress a false positive with an inline comment in the file, such as `# pylint: disable=...`.

- **Python.**  A change to a script or a module in `lib/python/` is clean when `ruff check`,
  `mypy --ignore-missing-imports`, and `pylint` all pass on the changed files and the script
  runs.
- **bash and sh.**  `shellcheck` and `shellharden` stay quiet on the scripts in `bin/`,
  `install.bash`, and any `*.bash` file.
- **C and C++ headers.**  In `link/.local/include/`, `make` compiles each header as its own
  translation unit under a strict `-Werror` warning set.  Every recipe ignores errors, so
  `make` exits 0 even when a header fails, and only its output shows the failure.
- **clang-tidy.**  `make lint` runs `clang-tidy` with the `.clang-tidy` in the repo root.  Run
  it from within the repo, because `clang-tidy` does not find that file from
  `~/.local/include/`.
  Its output is not clean, because some diagnostics are accepted, so judge only new ones.
  Fix the code rather than loosening flags.
- **Tests.**  After a change to a header or script that has a directory in `other/tests/`, run
  `make check` in that directory.  A failure makes `make` exit nonzero.  The tests use the
  installed header in `~/.local/include/` or the script found on `PATH`, so they check a change
  only where that is a symlink into this repo.
- `other/build-local/` and `other/generate-src/` have their own build and verify commands,
  which their sections below give.

The `/review` (C/C++) and `/review-py` (Python) skills wrap these checks into a structured
review.

## Conventions worth matching

- Every script and source file carries an SPDX header, `SPDX-FileCopyrightText: Steven Ward`
  and `SPDX-License-Identifier: MPL-2.0`.  Config files and vendored copies may lack one.
- Python scripts define `__author__`, `__license__`, and `__version__`, whose value is an ISO
  date string.  They also have a module docstring and, unless the script is a trivial stdin
  filter, a `main(argv: list[str] | None = None) -> int | None` called via
  `sys.exit(main())`.
- `install.bash` is the model for a bash script that takes options.  It factors its logic into
  functions and parses options with `getopts`, offering `-V` for the version and `-h` for help.
- Headers in `link/.local/include/` wrap a debug `assert` and its `<cassert>` include in
  `#if defined(DEBUG)`.  The check is off unless `DEBUG` is defined, whatever `NDEBUG` says.
  `make` never defines `DEBUG`, so to check that code, instantiate it in a test program built
  with `-DDEBUG`.
- A few files are vendored copies kept in sync with upstream, such as `lib/python/hsluv.py`,
  `bin/unimatrix`, and `bin/wttr`.  Make only upstream-reconciliation edits there,
  never local lint or style fixes, and exclude them from repo-wide sweeps.
- Some headers in `link/.local/include/` are copies of headers in the Castella and
  prng-test-bench repos, which `link/.local/src/Makefile` clones into `~/.local/src/`.  Treat
  them like the vendored copies.  The other repo's copy wins, so fix a defect there and sync it
  back.  A shared header stays here only while another header here includes it.
- Other repos, such as split-seconds and rdtsc_jitter_entropy, copy some headers from
  `link/.local/include/`.  The copy here is the original, so it stays whether or not another
  header here includes it.

## The utilities in `other/build-local`

`other/build-local` holds small, independent C and C++ command-line utilities and daemons.
Each lives in its own directory with exactly one source file and a `Makefile`, and the binary
takes the directory's name.  Paths such as `durfmt/Makefile` below are relative to
`other/build-local`.

### Building and verifying a utility

Run these from `other/build-local` to act on every utility, or from one utility's directory to
act on that one alone.

```sh
make            # build
make clean      # remove what the build wrote
make lint       # run clang-tidy with the .clang-tidy in the repo root
make install    # install to $DESTDIR$PREFIX/bin (PREFIX defaults to /usr/local)
make uninstall
```

The Makefiles add only `-MMD -MP` to the flags in the environment, so a shell that has not
sourced `envvars.bash` builds with the wrong standard and warning set.  `cpuavgd`, `netrxavgd`,
`nettxavgd`, and `printints` also include headers from `link/.local/include/`, which only the
`-iquote` in `CPPFLAGS` can find.  To compile one file by hand, use `$CC $CPPFLAGS $CFLAGS` or
`$CXX $CPPFLAGS $CXXFLAGS` rather than a bare `gcc`.

A change is verified when it adds no compiler warning and no clang-tidy diagnostic, and the
program still behaves as its `-h` text says.  Neither check is clean today, and neither one
fails the command, so compare the output before and after the change.  Fix the code rather than
adding flags to a Makefile.

### The per-utility Makefile

Every utility's `Makefile` is a copy of one template.  The C and C++ versions differ only in the
source extension and in which compiler and flags they name, and `isprime` adds `LDLIBS` for
GMP.  The `Makefile` in `other/build-local` runs each goal in every subdirectory, so a new
utility must support `all`, `clean`, `install`, `uninstall`, and `lint`.  Start a new one from
`durfmt/Makefile` for C or `dir_is_empty/Makefile` for C++.

### Utility code conventions

- A program that takes options defines `program_author`, `program_version`, and
  `program_license`, plus `print_version()` and `print_usage()`.  It parses options with
  `getopt` and a short-option string that starts with `"+:"`, and it always offers `-V` and
  `-h`.  The usage text has an `OPTIONS` section and sometimes a `SEE ALSO` section.
  `cpuavgd/cpuavgd.c` is the fullest example, and `isprime/isprime.cpp` shows `SEE ALSO`.
- C sources use C23 features such as `constexpr`, `nullptr`, and `[[maybe_unused]]`.
- `as_bool` and `dir_is_empty` are predicates for shell conditionals.  They exit 0 for true and
  1 for false.

### The daemons

`cpuavgd`, `netrxavgd`, and `nettxavgd` share one design by copy rather than by a shared source
file.  Each samples a counter in `/proc` or `/sys` every `-i MSEC` milliseconds and computes a
rate since the previous sample.  It prints the rate with `puts()`, or with `-f FILE` writes it
to a file that something like a status bar reads.

- `setitimer` raises `SIGALRM` for each sample, and the loop waits in `sigsuspend` between
  samples.
- `SIGUSR1` and `SIGUSR2` restart the timer.  `SIGHUP`, `SIGINT`, `SIGPIPE`, `SIGQUIT`, and
  `SIGTERM` set `done`, which ends the loop.
- The `atexit` handler removes the `-f` file only after one of those signals ends the loop.  An
  exit through `err()` leaves the file behind.
- The `-f` file is created with `O_CREAT | O_EXCL`, so it must not already exist.  The daemon
  keeps that descriptor open and rewrites the file in place each tick with `lseek`, `write`, and
  `ftruncate`.  Reopening the path instead would let the path be swapped for a symlink between
  writes.  The rewrite is not atomic, so a reader can see a short or empty value mid-write.

`netrxavgd` and `nettxavgd` differ only in reading `rx_bytes` or `tx_bytes` from
`/sys/class/net/<iface>/statistics/`.  A fix to one almost always belongs in the other.

## The generators in `other/generate-src`

`other/generate-src` holds the generators for the generated headers and modules under
`link/.local/`.  Each generator prints one complete source file to stdout and writes no file
itself.  The generators share no code, so a structure common to several of them is copied
rather than imported.

### Regenerating

`bash other/generate-src/generate-files.bash` runs every generator and writes each one's output
into `link/.local/`.  It works from any directory, because it changes to its own directory first
and finds the repo root with `git rev-parse`.  It then prints `git diff`, `git commit`, and
`git checkout` commands for the user to choose from.  Leave the commit to the user.

`generate-files.bash` is the one list of every generator and the path its output goes to.  To
regenerate one output, run its generator and redirect its output to that path.  A redirect
typed by hand empties the file even when the generator fails.

`generate-files.bash` replaces an output only when its generator succeeds, and it stops at the
first failure without printing its commands.  The outputs written before the failure are
already regenerated, so discard them with `git checkout` if a partial run is not wanted.

Regeneration is not expected to be diff-free.  Every banner carries a timestamp, and some
outputs depend on the host or on upstream data.

### Generator requirements

- `generate-math-const.py` and `generate-scaled-const.py` need the `gmpy2` package for the
  `python3` that runs them.
- `generate-ascii.py` imports `ascii_const` from `link/.local/lib/python/`, a hand-written
  module, so it needs the dotfiles installed and `envvars.bash` sourced.
- `generate-x11_colors.bash` needs network access.

### Verifying a generator

Verify a changed generator with the Python and shell checks above, then run it and read the
diff of its output.

### The banner

Every output starts with the SPDX header and a banner comment, `Generated by "<script>" on
<UTC ISO timestamp>` followed by `system information: <platform.platform()>`.  Each generator
writes the banner itself, so a new generator copies the format from an existing one.

### Generator notes

- **`generate-x11_colors.bash`.**  It downloads `dix/color.c` from the X.Org xserver repo on
  GitLab and pipes its `BuiltinColors[]` table through `filter-oscolor.py`, which emits a
  Python dict and drops the names spelled with "grey".  The script then appends a hand-written
  table of the ANSI 256 colors.  Its output follows upstream changes, so its diff is the least
  predictable.
- **`generate-gcc-machine-modes-typedefs.py`.**  It compiles a test program with the installed
  `gcc` for each machine mode and emits only the modes that compile, so its output depends on
  the compiler.  Regenerate it after a GCC upgrade.
- **`generate-math-const.py` and `generate-scaled-const.py`.**  Both compute their constants in
  a 256-bit IEEE `gmpy2` context.  `generate-scaled-const.py` emits `⌊2ⁿ × frac(√p)⌋` for the
  first primes, each with a `(popcount = ...)` comment.
- **`generate-ascii.py`.**  It builds `std::string_view` and `std::array` tables from the string
  constants in `ascii_const`, escaping them through a `str.maketrans` table.  A new constant in
  `ascii_const.py` needs its own `var_name_to_var_value[...]` entry in the generator.

## Commits

End commit messages with the `Co-Authored-By` trailer.  Leave filenames out of the summary
line, and describe the change rather than which files it touched.
