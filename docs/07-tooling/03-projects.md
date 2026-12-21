# Projects

A project is a directory holding a `jello.json` manifest. It names where the project's sources and
tests are and what packages it depends on, so that `jelloc run`, `jelloc test`, `jelloc deps.get`,
`jelloc deps.install` and `jelloc --release` can find them without `--path` flags.

```text
hello/
  jello.json
  .formatter          jelloc fmt's settings, if any
  jello.lock          written by deps.get
  src/
    main.jello
    app/Names.jello
  tests/
    app/Names.test.jello
  packages/           written by deps.get
    greet/            a link into the package store
  jdll/               native libraries, if any
  build/              written by run, test and --release
```

```text
{
  "name": "hello",
  "version": "0.1.0",
  "dependencies": {
    "greet": "1.2.0"
  }
}
```

A plain `jelloc main.jello --out main.jlo` never reads a manifest; the subcommands do (see
[jelloc](01-jelloc.md#subcommands)), and so does a compile that leaves out its input or `--out`
(see [Defaults](01-jelloc.md#defaults)).

## Making a project

`jlo_tool init [dir] [--name name]` makes a project in `dir`, by default the current directory:
a `jello.json` with the name (by default the directory's), version `0.1.0` and no dependencies, a
`src/Main.jello` that returns `"Hello, world!"`, and a `.gitignore` for `build/` and `packages/`.
It does not overwrite an existing `jello.json`.

```sh
jlo_tool init hello
cd hello
jelloc run
```

## The manifest

`jello.json` holds one JSON object. The compiler reads these keys and ignores any others:

| Key | Value | Default |
|-----|-------|---------|
| `name` | the project's name, which names the module `jelloc` writes to `build/` | the directory's name |
| `entry` | the entry module, which `jelloc` and `jelloc run` compile when given no file | `Main.jello` in `src` |
| `src` | the source directory, a root for imports | `"src"` |
| `test` | an object whose `dirs` is an array of test directories | `{"dirs": ["tests"]}` |
| `dependencies` | an object naming each package the project uses (below) | none |
| `dev_dependencies` | packages only the project's own tests use, named as in `dependencies` | none |
| `package_paths` | an array of directories that also hold packages, as `<dir>/<name>/` | none |
| `jdll` | the directory of the project's native libraries | `"jdll"` |
| `release` | what `--release` adds to a release and how it archives it (see [Releasing an app](#releasing-an-app)) | none |

`deps.get` also needs `name`, and a package's manifest needs `name` and `version` (see
[Dependencies](#dependencies)). Paths are relative to the project's directory.

A manifest that is not valid JSON, is not an object, or gives a key a value of the wrong kind is
an error located in the manifest itself:

```text
jello.json:1:27: "src" must be a string [E0211]
{ "name": "hello", "src": 3 }
                          ^
```

## Which project

- `jelloc run file.jello` uses the nearest directory at or above the file's that holds a
  `jello.json`.
- `jelloc test [dir...]`, `jelloc deps.get [dir]` and `jelloc deps.install [dir]` use the nearest
  at or above the first directory given, or else the current directory.
- `jelloc` with no input or no `--out`, `jelloc --release`, and `jelloc run` with no file, use the
  nearest at or above the current directory.

Outside a project, `run` compiles the file as a plain compile would, and `test` needs its
directories given.

## Source roots in a project

Imports are looked for under these roots, in order (see
[Modules](../05-modules.md#source-roots)):

1. for `test`, the test directories, so that tests can import helpers kept beside them;
2. the entry file's directory, for `run`;
3. each `--path` directory;
4. the project's `src`;
5. each dependency's source directory: its manifest's `src` (by default `src`) within
   `packages/<name>/`, or else within `<dir>/<name>/` for the first `package_paths` directory that
   has it. A package's own dependencies follow, found the same way, so every package of the
   project, direct or not, is a root;
6. for `test`, the packages that only `dev_dependencies` reach, found the same way.

`std.*` modules still come from `--std` or `JELLO_STD_PATH`.

A dependency that is in none of those places is an error at its entry in the manifest:

```text
jello.json:5:14: package greet is in none of packages; run `jelloc deps.get` [E0212]
    "greet": { "path": "../greet" }
             ^
```

## Dependencies

Each key of `dependencies` is a package's name, and its value says where the package comes from:

| Value | Source |
|-------|--------|
| `"1.2.0"` | a released version: the archive of tag `1.2.0` of the package's repository |
| `{"github": "owner/repo", "tag": "v1.2.0"}` | the archive of that tag of a GitHub repository |
| `{"github": "owner/repo", "commit": "3f2a9c1"}` | the archive of that commit |
| `{"path": "../greet"}` | a directory on disk, relative to the project; only in the project's own `jello.json` |

`dev_dependencies` names packages in the same way, for the project's own tests, such as a test
library. They are fetched like the rest, but are source roots only for `jelloc test`, so the
program cannot import them, and only the project's own count: a package's `dev_dependencies` are
never fetched for the projects that use it. A package named in both must come from the same
place, and is then an ordinary dependency.

```text
"dev_dependencies": {
  "degust": {"github": "Lazarus404/degust", "tag": "0.1.0"}
}
```

`jelloc deps.get` fetches every dependency, and theirs in turn, into the
[package store](#the-package-store), and links each one from `packages/<name>/`. A path dependency
is linked there straight from its directory, so edits to it are seen at once. The command reports
what it did on standard error (`fetched greet 1.2.0`, `linked greet 1.2.0` for a version the store
already holds, `linked greet to ../greet`, `using greet 1.2.0 installed from /src/greet`,
`removed old`, or `dependencies up to date`), and exits 0 on success and 1 on failure.

- A package is a directory with a `jello.json` whose `name` is the dependency's name and which has
  a `version`; a fetched version must be the version asked for. An archive may hold the package at
  its top or in its one directory, as GitHub's do, and may not hold symbolic links.
- `jello.lock`, beside `jello.json`, records each fetched package's version, archive URL and
  SHA-256. A later `deps.get` reuses a package that matches its lock entry, and refetches one
  that does not; a fetched archive whose SHA-256 differs from the one pinned is an error. Commit
  the lock to get the same packages everywhere.
- There is one copy of each package. Two manifests that ask for one package from different
  sources are an error.
- Anything in `packages/` that no manifest asks for any more is removed; the store keeps its copy.
- Only the project's own manifest may name a `path`; a fetched package that names one is an
  error, since its path could reach anywhere on disk.

A released version is fetched from the registry at `JELLO_REGISTRY_URL` when that is set, and
otherwise from the GitHub repository of the package's name under the owner `Lazarus404`, or the
owner `JELLO_DEPS_GITHUB_ORG` names.

### The package store

The package store holds the packages of every project on the machine, shared between them: each
fetched archive as `<name>/<version>+<hash>/`, where the hash is of the archive's URL, so that one
version from two places is two copies, and each installed package as `<name>/<version>/`. It is `packages/` in `JELLO_HOME`, which the installer sets to where
it put Jello; without it, the store is in `~/.jello/packages`, or `%LOCALAPPDATA%\jello\packages`
on Windows.

- `deps.get` fetches an archive the store lacks, and links one it has, with the SHA-256 the lock
  pins, without fetching it again. Beside each copy, a `.json` file of the same name records where
  it came from.
- `jelloc deps.install [dir]` copies the package at or above `dir` into the store as its manifest's
  `name` and `version`, replacing any copy of that version, and reports
  `installed greet 1.2.0 from /src/greet`. It leaves out names that start with `.`, such as `.git`,
  and the `build`, `packages`, `tmp` and `log` directories at its top, and refuses a package that
  holds a symbolic link.
- An installed copy is used, as it is, by every project that asks for its version and has no lock
  entry for it, which is how a package that is not released yet, or a local change to one that is,
  gets to the projects that use it. It has no archive, so it is not added to the lock. A version
  the lock pins is always the archive it pins: `deps.get` says that the installed copy is not used
  (`jello.lock pins greet 1.2.0, so the copy installed from /src/greet is not used`), and removing
  the package's lock entry lets the project use it.

```sh
cd ../greet && jelloc deps.install    # installed greet 1.2.0 from /src/greet
cd ../hello && jelloc deps.get        # using greet 1.2.0 installed from /src/greet
```

`package_paths` names directories that already hold packages, such as a directory of vendored
copies or the other packages of a monorepo. The compiler finds a dependency there when
`packages/` does not have it; `deps.get` does not use them.

## Running a program

```sh
jelloc run [--std dir] [--path dir]... src/Main.jello [args...]
```

`run` compiles the file, or the project's entry module when it is given no file, into
`build/run/<name>.jlo` in the project, and then runs it with `jello`, passing it the arguments
after the file. Its exit status is the program's. The options
before the file are `jelloc`'s; everything after it is the program's, flags included.

When the project or any of its packages has a native library directory (`jdll` in its manifest,
by default `jdll/`), `run` and `test` pass those directories to `jello` with `--jdll-path`.
Outside a project, `run` passes the file's own directory, and `jdll/` in it, so a program finds
the native libraries beside its source as it would beside a module compiled there (see
[Native libraries](06-native-libraries.md)).

## Running tests

```sh
jelloc test [--std dir] [--path dir]... [dir...] [-- args...]
```

`test` finds every `*.test.jello` file under the directories, or else under the project's test
directories that exist, and compiles them into one test binary, `build/test.jlo`, which it runs.
The arguments after `--` go to the test binary, which takes `-v`, `--run` and `--list`, and the
tests' own options after a further `--`:

```sh
jelloc test -- -v --run app/Names
```

Writing tests is described in [Testing](04-testing.md).

## Building an executable

`jelloc` in the project writes the module `build/<name>.jlo`, and `jello --boot` turns it into an
executable (see [jello](02-jello.md#executables)):

```sh
jelloc
jello --boot --bundle -o build/hello build/hello.jlo
```

That executable is for this machine, which has Jello. To hand a program to someone who has not,
make a release.

## Releasing an app

```sh
jelloc --release [--out dir]
```

`--release` compiles the project's entry module into `build/<name>.jlo`, as `jelloc` alone does,
and makes from it, with `jlo_tool release`, a folder that runs on a machine without Jello, named
for the project's `name` and `version` and the system it is made on, and an archive of it:

```text
build/release/
  hello-1.2.0-macos-arm64/
    hello                 the program, a sealed executable
    jdll/                 the native libraries it loads, std.jdll among them
      std.jdll
    licenses/             Jello's, the project's and its packages'
      jello.txt
      hello.md
      greet
    README.md             the assets jello.json names
    etc/hello.conf
    release.json          what the release holds
  hello-1.2.0-macos-arm64.tar.gz
  hello-1.2.0-macos-arm64.tar.gz.sha256
```

The system is named as `std.sys.Platform` names it: `macos`, `linux` or `windows`, then `arm64`
or `x64`. A release is for the system it is made on; on Windows the program is `hello.exe`.

- **The program** is the module as an executable, made by `jello --boot --bundle --sealed` (see
  [Executables](02-jello.md#executables)), with the native libraries it loads in `jdll/` beside
  it: those of the project and its packages, and the installation's own, never a copy left in
  `build/` or the current directory, or on `JELLO_JDLL_PATH`. It is sealed: it looks for them
  only there and in its own folder, never in the current directory, `JELLO_JDLL_PATH` or an
  installation, so it loads the libraries it was released with wherever it runs.
- **Assets** are the files the manifest's `release.assets` lists, copied in as they are. Each is
  a path in the project, copied to the same path in the release, or `{"from": ..., "to": ...}`,
  copied from `from` in the project to `to` in the release. A directory is copied with everything
  in it, but for names that start with `.`. Paths are relative, and may not leave the project or
  the release with `..`; an asset may not be a symbolic link, take a place another file has, or
  be `release.json`.
- **Licences** go in `licenses/`: Jello's own, from `licenses/` beside the installation's `bin/`,
  which cover the VM and the libraries it vendors; the project's; and those of each package the
  program runs with, its `dependencies` and theirs, but not `dev_dependencies`. A project's or a
  package's licence is each file at its top whose name starts `LICENSE`, `LICENCE` or `COPYING`,
  in any case, renamed for its owner: `LICENSE.md` of `greet` becomes `greet.md`. When that name
  is taken, as by a second licence or one of Jello's, the owner's name and the file's whole name
  are used instead, in the order of the file names: `COPYING` and `LICENSE` of `greet` become
  `greet` and `greet-LICENSE`. `--release` warns of anyone without one, and releases all the
  same.
- **`release.json`** names the project, its version, the system, the Jello release that made it,
  and every other file in the folder with its SHA-256:

```text
{
  "name": "hello",
  "version": "1.2.0",
  "os": "macos",
  "arch": "arm64",
  "jello": "0.2.2",
  "files": {
    "README.md": "35b902d2…",
    "hello": "896e70ad…",
    "jdll/std.jdll": "13643f65…"
  }
}
```

The release is made in a hidden folder beside where it goes. There, `jello --check-boot` loads its
program and every native library it needs, as it will on another machine, and runs nothing, and
the folder is archived, as `.tar.gz`, or `.zip` on Windows, with its SHA-256 beside it in a file
`sha256sum -c` reads. Only then do the folder and archive take the place of the last release; a
program that does not load, or an archive that cannot be made, is reported, and nothing is
released.

The manifest's `release` object holds:

| Key | Value | Default |
|-----|-------|---------|
| `assets` | an array of paths, or of `{"from", "to"}` objects | none |
| `archive` | `"tar.gz"`, `"zip"`, or `"none"` for no archive | `"zip"` on Windows, else `"tar.gz"` |

```text
{
  "name": "hello",
  "version": "1.2.0",
  "dependencies": { "greet": "1.2.0" },
  "release": {
    "assets": ["README.md", { "from": "config/example.conf", "to": "etc/hello.conf" }]
  }
}
```

`--out dir` puts the release in `dir` instead of `build/release/`. A `.zip` is made with `tar`,
except on Linux, where it needs `zip`.

### Finding assets from a program

A released program finds its assets beside its own executable, whose path
`std.sys.Platform.executable()` gives. Under `jelloc run` that is the `jello` binary, so a
program that also runs that way should take the path, or a directory, as an argument too:

```jello
// expect: true
import { executable } from std.sys.Platform;
import { dirname } from std.io.Path;

let home = dirname(executable());
home != ""
```
