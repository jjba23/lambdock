;;; lambdock -- hyper-hackable desktop dock for Wayland
;;;
;;; SPDX-License-Identifier: MIT
;;; Copyright © Josep Bigorra <jjbigorra@gmail.com>

(define-module (maak)
  #:export (add-libs agents arch-build build clippy container-build 
            container-run deb-build debug-run default diagrams docs 
            fetch-skill flatpak-build i18n-update nix-build nix-run nix-test 
            push-docker-latest push-docker-tag repl rpm-build run slurp test 
            vendor version version-check sync-version release)
  #:declarative? #t
  #:use-module (maak maak)
  ;; A release finds a version by a pattern rather than by a
  ;; line number.
  #:use-module (ice-9 regex)
  #:use-module ((ice-9 rdelim) #:select (read-line))
  ;; The container helpers are imported under a prefix because the
  ;; tasks below are named the way maak exposes them on the command
  ;; line -- `maak container-build' -- and a task may not shadow the
  ;; helper it calls.
  #:use-module ((maak container) #:prefix ct:)
  ;; The Nix helpers are imported the same way: two of the tasks below are
  ;; named `nix-build' and `nix-run'.
  #:use-module ((maak nix) #:prefix nx:)
  ;; The task named `run' shadows the shell builtin of that name for the rest
  ;; of this file, so every command here is started through `dsl:run' -- the
  ;; builtin under the name of the module it comes from -- instead.
  #:use-module ((maak dsl) #:prefix dsl:)
  ;; `scandir' is what the `diagrams' task walks resources/diagrams with.
  #:use-module (ice-9 ftw))

;;; ===== Maak tasks =======

(define project-name
  'lambdock)

;; The URL for the CSS stylesheet used to style API documentation.
(define api-docs-css-url
  "https://jointhefreeworld.org/static/css/jointhefreeworld.css")

(define (run)
  "Run lambdock with Guix"
  ;; Nothing of the right name running is not a failure, so the command is
  ;; allowed to say so instead of the task dying on `pkill''s non-zero exit.
  (dsl:run (list "pkill" "lambdock") #:allow-failure? #t)
  (time-machine-program-shell (list "lambdock")
                              #:verbose? #t))

(define (test)
  "Build and run the whole test suite headlessly.

The shell wrapper only applies to the first command, so the plan is run by one
inner `sh -c' instead of a bare `&&': otherwise `cargo' would execute outside
the Guix environment.

The suite needs no display: every test is a decision, so it runs where the
manifest shell does. `cargo test' is the suite -- the Rust tests and, as one
integration test, the Scheme modules' own -- and `cargo clippy --all-targets' is
the lints. Both pass `--offline --locked', because the crate graph is vendored
under rust/vendor and Cargo.lock is the only lock a sandbox may resolve against.

The cargo target directory is thrown away first: the Byggsteg job clone survives
between jobs, and a tree built by a different toolchain can leave artifacts that
no longer match the checked out sources. Rebuilding from scratch also means the
passing tests are the ones that match this commit."
  (time-machine-manifest-shell
   (list "/bin/sh" "-c"
         ;; One token, because it is one shell script.
         (~ "'~a'"
            (string-join
             (list "set -eu"
                   ;; `clippy-driver' links the binaries it builds without the
                   ;; rpath `rustc' bakes in, so the loader finds no
                   ;; `libgcc_s.so.1' when cargo runs a workspace build script.
                   ;; The compiler's own lib directory is what the missing
                   ;; rpath would have said.
                   "export LD_LIBRARY_PATH=\"$(dirname \"$(command -v rustc)\")/../lib\""
                   "cargo clean"
                   "cargo test --offline --locked"
                   ;; Cargo looks for a subcommand in `$CARGO_HOME/bin' before the
                   ;; PATH, and that is where rustup keeps the host's
                   ;; `cargo-clippy' -- a second toolchain whose artifacts this
                   ;; shell cannot run. A home of its own leaves the shell's
                   ;; clippy, the one that matches its rustc, to be found.
                   "CARGO_HOME=\"$PWD/target/cargo-home\" cargo clippy --offline --locked --all-targets")
             "; ")))
   #:verbose? #t))

(define (clippy)
  "Lint the crate in the pinned environment, in both build configurations.

Both, because `LAMBDOCK_HAVE_X11' is a build option and not a runtime one: a
change that only touches the Wayland half can still break the X11 one, and the
suite's gate has to see it.

It is a task of its own, and not just a line in `test', because of a cargo rule
that bites whoever types `cargo clippy' by hand: cargo looks for a subcommand in
`$CARGO_HOME/bin' *before* the PATH, and that is where rustup keeps the host's
`cargo-clippy' -- a second toolchain, whose artifacts this shell cannot run. A
cargo home of its own leaves the shell's clippy, the one that matches its rustc,
to be found."
  (time-machine-manifest-shell
   (list "/bin/sh" "-c"
         (~ "'~a'"
            (string-join
             (list "set -eu"
                   ;; `clippy-driver' links the binaries it builds without the
                   ;; rpath `rustc' bakes in, so the loader finds no
                   ;; `libgcc_s.so.1' when cargo runs a workspace build script.
                   "export LD_LIBRARY_PATH=\"$(dirname \"$(command -v rustc)\")/../lib\""
                   "CARGO_HOME=\"$PWD/target/cargo-home\" cargo clippy --offline --locked --all-targets"
                   "LAMBDOCK_HAVE_X11=1 CARGO_HOME=\"$PWD/target/cargo-home\" cargo clippy --offline --locked --all-targets")
             "; ")))
   #:verbose? #t))

(define (repl)
  "Development REPL."
  (time-machine-manifest-shell
   (list "guile" "-L" "./src"
         "-c" "'((@ (ares server) run-nrepl-server))'")))

(define (docs)
  "Generate the Scheme layer's API reference and render it as HTML.

The dock is a Rust program with a Guile layer, and the two are documented
separately: `cargo doc' is the Rust API and is not run here, while this task
reads `scheme/lambdock' and writes what dokgen extracts from it.  Dokgen loads
the modules rather than parsing their text, so every exported procedure that
has a docstring is in the reference.

`doc/' holds the hand-written manual (docs/*.org); the generated chapter goes
to `doc/api' and its rendering to `doc/api-dist', so neither replaces a page.
Beside the Texinfo dokgen writes the stylesheet and the script the page is read
with, and a directory of diagrams for the docstrings that carry one; Texinfo
copies neither, so both are put beside the page that points at them."
  (delete-file-recursively "doc/api")
  (time-machine-manifest-shell
   (list "dokgen" "api"
         "--destination" "doc/api"
         "./scheme/lambdock")
   #:verbose? #t)
  (mkdir-p "doc/api-dist")
  (time-machine-manifest-shell
   (list "texi2any" "-v" "--html" "--no-split"
         (~ "--css-ref=~a" api-docs-css-url)
         "-I" "doc/api"
         "-c" (shell-quote
               (string-append
                "EXTRA_HEAD="
                "<link rel=\"stylesheet\" href=\"dokgen.css\">"
                "<script src=\"dokgen.js\" defer></script>"))
         "-o" "doc/api-dist/index.html"
         "./doc/api/index.texi")
   #:verbose? #t)
  ;; `dokgen' writes the stylesheet, the script, the bundled Mermaid and the
  ;; chapter's index beside the Texinfo, and `texi2any' copies none of them, so
  ;; the names are read off the directory rather than listed here.
  (for-each (lambda (name)
              (cp (~ "doc/api/~a" name) "doc/api-dist"
                  #:force? #t #:verbose? #t))
            (scandir "doc/api" (lambda (name) (string-prefix? "dokgen" name))))
  (when (file-exists? "doc/api/diagrams")
    (cp "doc/api/diagrams" "doc/api-dist" #:force? #t #:verbose? #t)))

(define (diagrams)
  "Render every mermaid source under resources/diagrams to the SVG beside it.

A diagram is committed twice -- the source and the rendering -- so reading the
README needs no renderer.  `mmdc' is a JavaScript tool the pinned shell does not
carry, so it is looked up on $PATH, where `npm install --global
@mermaid-js/mermaid-cli' puts it."
  (for-each
   (lambda (name)
     (let* ((source (in-vicinity "resources/diagrams" name))
            (image (string-append (string-drop-right source 4) ".svg")))
       (dsl:run (list "mmdc" "-i" source "-o" image
                      "--backgroundColor" "transparent")
                #:verbose? #t)))
   (scandir "resources/diagrams"
            (lambda (name)
              (and (not (member name '("." "..")))
                   (string-suffix? ".mmd" name))))))

(define c-packages
  (make-parameter (string-join (map symbol->string
                                    '(gtk4 guile-3.0 gtk4-layer-shell-0
                                           libx11
                                           wlr-protocols)) " ")))

(define (add-libs)
  (delete-file-recursively ".ccls")
  ;; A pipe and an append-redirection, so this is one of the lines that needs a
  ;; shell.  Every part is a word of it, and `tr''s second set is the `\n'
  ;; escape the shell hands over as a newline character.
  (time-machine-manifest-shell
   (append (list "pkg-config" "--cflags")
           (string-split (c-packages) #\space)
           (list "|" "tr" "' '" "'\n'" ">>" ".ccls"))
   #:verbose? #t)
  (cat ".ccls"))

(define deb-packages
  (make-parameter (map symbol->string
                       '(build-essential debhelper
                                         devscripts
                                         cme
                                         lintian
                                         pkg-config
                                         gettext
                                         libgtk-4-dev
                                         libgtk4-layer-shell-dev
                                         guile-3.0-dev
                                         libwayland-dev
                                         libx11-dev
                                         libglib2.0-dev-bin
                                         wayland-protocols))))

(define (deb-build)
  "Build .deb package (unsigned)"
  (dsl:run (list "apt" "update")
           #:sudo? #t
           #:verbose? #t)
  (dsl:run (append (list "apt" "install" "-y")
                   (deb-packages))
           #:sudo? #t
           #:verbose? #t)

  (dynamic-wind
    ;; Setup: create temporary symlink at project root
    (lambda ()
      (ln-s "packaging/debian" "debian"
            #:force? #f
            #:verbose? #t))

    ;; Execution: run debian build commands against ./debian
    (lambda ()
      (dsl:run (list "mk-build-deps" "-i" "-r" "debian/control")
               #:sudo? #t
               #:verbose? #t)
      (dsl:run (list "debuild" "-b" "-uc" "-us")
               #:verbose? #t))

    ;; Cleanup: remove symlink safely (leaves packaging/debian intact)
    (lambda ()
      (rm-rf "debian"
             #:verbose? #t))))

(define (arch-build)
  "Build Arch Linux package (.pkg.tar.zst)"
  (dsl:run (list "makepkg" "-si")
           #:verbose? #t)
  (dsl:run (list "namcap" "packaging/arch/PKGBUILD")
           #:verbose? #t))

(define rpm-packages
  (make-parameter (map symbol->string
                       '(rpm-build rpmdevtools
                                   gcc
                                   pkgconfig
                                   gettext
                                   gtk4-devel
                                   gtk4-layer-shell-devel
                                   guile30-devel
                                   libwayland-client-devel
                                   libX11-devel))))

(define (rpm-build)
  "Build RPM package for openSUSE and Fedora/RHEL"
  (let* ((latest-tag (git-describe-tag))
         ;; `git describe' prints nothing in a dry run, and a version is not
         ;; derived from nothing: the tag is kept as it came when it carries no
         ;; leading `v'.
         (latest-tag-num (cond [(string=? latest-tag "") ""]
                               [(string-prefix? "v" latest-tag)
                                (string-drop latest-tag 1)]
                               [else latest-tag]))
         (sources (~ "~a/rpmbuild/SOURCES" (home-dir)))
         (specs (~ "~a/rpmbuild/SPECS" (home-dir)))
         (rpms (~ "~a/rpmbuild/RPMS/x86_64" (home-dir)))
         (srpms (~ "~a/rpmbuild/SRPMS" (home-dir))))
    (dsl:run (list "rpmdev-setuptree")
             #:verbose? #t)
    (git-archive-tar (~ "~a/lambdock-~a.tar.gz" sources latest-tag-num)
                     #:prefix (~ "lambdock-~a/" latest-tag-num)
                     #:revision latest-tag)
    (cp "packaging/opensuse/lambdock.spec" specs
        #:verbose? #t)
    (dsl:run (list "rpmbuild" "-ba" (~ "~a/lambdock.spec" specs))
             #:verbose? #t)
    (dsl:run (list "ls" (~ "~a/lambdock-[0-9]*.rpm" rpms))
             #:expand? #t)
    (let ((latest-rpm
           (string-trim-both
            (capture (~ "ls -t ~a/lambdock-[0-9]*.rpm | head -n 1" rpms))))
          (latest-src-rpm
           (string-trim-both
            (capture (~ "ls -t ~a/lambdock-[0-9]*.rpm | head -n 1" srpms)))))
      (cp "packaging/opensuse/lambdock-rpmlintrc" rpms
          #:verbose? #t)
      (dsl:run (list "rpmlint" latest-rpm)
               #:verbose? #t)
      (cp "packaging/opensuse/lambdock-rpmlintrc" srpms
          #:verbose? #t)
      (dsl:run (list "rpmlint" latest-src-rpm)
               #:verbose? #t))))

(define (nix-test)
  "Run Nix flake checks and test phase"
  (nx:nix-flake-check #:flake "."
                      #:verbose? #t))

(define (nix-build)
  "Build Nix package"
  (nx:nix-flake-build #:flake "."))

(define (nix-run)
  "Run Nix package"
  (nx:nix-run '()))

(define (default)
  "List the tasks this project defines."
  (list-tasks))

(define (container-build)
  "Build Container image"
  (ct:container-build "." #:tag "lambdock:latest" #:verbose? #t))

(define (container-run)
  "Run Container image"
  ;; `$(id -u)' and `$WAYLAND_DISPLAY' were the shell's way of naming the
  ;; session's runtime directory and socket; they are asked for in Scheme here,
  ;; so the whole command line is arguments rather than words a shell splits.
  ;; The flags without a `container-run' keyword -- `--userns', `--ipc' and
  ;; `--device' -- are what the escape hatch is for.
  (let* ((user-id (number->string (getuid)))
         (runtime-dir (or (getenv "XDG_RUNTIME_DIR")
                        (~ "/run/user/~a" user-id)))
         (wayland-display (or (getenv "WAYLAND_DISPLAY") ""))
         (home (home-dir))
         (socket (~ "~a/~a" runtime-dir wayland-display)))
    (ct:container
     (list "run" "--detach" "--rm"
           "--name" "lambdock"
           "--network" "host"
           "--userns=keep-id"
           "--ipc=host"
           "--device" "/dev/dri"
           "--env" (~ "XDG_RUNTIME_DIR=~a" runtime-dir)
           "--env" (~ "WAYLAND_DISPLAY=~a" wayland-display)
           "--env" (~ "HOME=~a" home)
           "--volume" (~ "/run/user/~a:/run/user/~a:z" user-id user-id)
           "--volume" (~ "~a:/run/user/~a/~a:ro" socket user-id
                         wayland-display)
           "--volume" (~ "~a:~a" home home)
           "--volume" "/usr/share/icons:/usr/share/icons:ro"
           "--volume" "/usr/share/applications:/usr/share/applications:ro"
           "lambdock:latest")
     #:verbose? #t)))

(define (push-docker-latest)
  "Push the latest locally generated Docker image to Dockerhub."
  (ct:container (list "push"
                      (~ "localhost/~a:latest" project-name)
                      (~ "docker.io/jjba23/~a:latest" project-name))
                #:verbose? #t))

(define (push-docker-tag)
  "Push the locally generated Docker image to Dockerhub."
  (git-fetch "--all")
  (let ((latest-tag (git-describe-tag)))
    (ct:container (list "push"
                        (~ "localhost/~a:latest" project-name)
                        (~ "docker.io/jjba23/~a:~a" project-name latest-tag))
                  #:verbose? #t)))

(define (vendor)
  "Regenerate rust/vendor/ after changing rust/Cargo.toml.

The crate graph is vendored so `cargo build --offline` works in a sandbox: the
Guix and Nix recipes both build with no network, and `.cargo/config.toml` at the
tree root points at rust/vendor. `cargo vendor` rewrites both, and the Cargo.lock
it resolves has to be committed with them."
  (dsl:run (list "cargo" "vendor" "--manifest-path" "rust/Cargo.toml"
                 "rust/vendor")
           #:verbose? #t))

(define (i18n-update)
  "Update .pot and .po files based on the source code."
  ;; Three steps of the same build, each run where it happens rather than as
  ;; one `&&' chain inside a single shell: the one that fails is the one that
  ;; says so.
  (time-machine-manifest-shell (list "make" "i18n")))

(define (build)
  "Build the dock."
  (time-machine-program-shell (list "make" "build")))

(define (debug-run)
  "Debug run lambdock."
  (build)
  (dsl:run (list "gdb" "--args" "rust/target/release/lambdock")))

(define (flatpak-build)
  "Build Flatpak package."
  (dsl:run (list "flatpak" "install" "--user" "flathub"
                 "org.gnome.Platform//50" "org.gnome.Sdk//50"))
  (dsl:run (list "flatpak-builder" "build-dir"
                 "packaging/flatpak/org.jointhefreeworld.lambdock.yaml"
                 "--force-clean")))

;;; ====== Agent skills ======

;;; `run' names a task in this file, so the shell helper is reached through the
;;; module it comes from.

;;; AGENTS.md is generated, never edited by hand.  The section has two halves:
;;; the data below, which is this project's, and the task itself, which is not.
;;; Another repository copies the whole section and replaces the data - the
;;; header, the pinned skills (repository, commit, path, licence) and the
;;; practices - and `maak agents' writes its own AGENTS.md.  Regeneration is
;;; deterministic: the same pins and the same text produce the same file, byte
;;; for byte, and it needs nothing but curl.  The skill URLs assume GitHub, so a
;;; skill hosted elsewhere needs a URL of its own.

(define ponytail-commit
  "96608e078b2d5ea607c5c3b8b5a54d1c1fba6846")

(define tdd-commit
  "22f0b463e7a5e579904dd6211a520321035526f7")

;;; Name, repository, commit, the path the repository keeps the skill at and the
;;; licence.  A skill arrives whole: trimming it means scanning for headings, and
;;; such a scan cannot tell a heading from a `##' line inside a code fence.
(define agent-skills
  (list (list "ponytail"
              "DietrichGebert/ponytail"
              ponytail-commit
              "skills/ponytail/SKILL.md"
              "MIT")
        (list "test-driven-development"
              "obra/superpowers"
              tdd-commit
              "skills/test-driven-development/SKILL.md"
              "MIT")))

(define agent-skills-dir
  "reports/agent-skills")

(define agents-header
  "# AGENTS.md

Generated by `maak agents` from the pinned skills and the practices in
`maak.scm`; edit that task, never this file.  The pins and the text are the whole
input, so regenerating gives the same document.  The repository's own rules win
over general advice, and the narrowest rule here wins over the broadest.
")

;;; Practices this project keeps.  They are short on purpose: a rule a reader
;;; checks in a second is a rule that gets followed.  The pinned skills are the
;;; long form of the same habits.
(define agent-practices
  (list
   "## Documentation

- Every user-visible change reaches the documentation: the page that owns the
  feature, the manual page for a flag or an environment variable, and the
  release notes under the unreleased heading.
- Keep the table of contents in step with the headings.  A section with no entry
  is a section nobody finds.
- The guide is Org: one `*` heading per page, `**` for sections, `#+TITLE` and
  `#+EMAIL` at the top, a `CUSTOM_ID` on anything linked from elsewhere, and
  `file:` links between pages.
- Explain why and when, never what: the code already says what.  A docstring's
  first line works as a summary on its own.
- Spell an identifier the way the code spells it - the exact name, not a
  description of it.
- An example must run as written, copied from a real invocation.
- No promises about the future and no changelog in the guide; history lives in
  the release notes.
"
   "## Security

- No secrets in the tree.  Tokens, keys and passwords arrive through the
  environment, and no recipe, workflow or example embeds one.
- Validate at the edge: anything from a file, a report, a path or a subprocess
  is untrusted until it has been checked.
- Never build a shell string out of data.  Tasks pass argument lists, and Guile
  calls `(system \"program\" \"arg\")` or `open-pipe*`, never a command
  assembled with `string-append`.
- Do not `eval` or `read` input you did not write; parse with `(json)` or a
  reader built for the format.
- Escape what leaves the process: a name that came from input is escaped when
  it is written to XML, HTML or a data file.
- Fail closed.  A file that cannot be read is an error, not an empty result.
- Input never chooses the path of a written file; writes stay inside the
  directory reserved for them.
- A dependency is a security decision: it must be needed, MIT compatible and
  pinned.
- Report a vulnerability privately, not in a public issue.
"
   "## Performance

- Measure first.  A before and after belongs in the benchmark, and a speedup
  claimed without a number is not a speedup.
- Prefer not doing the work: cache it, skip it, batch it, or delete the call,
  before making the call faster.
- Then the algorithm, then the data structure (hash table, vector), then the
  micro-optimisation.  In that order, for that reason.
- Guile specifics: keep module resolution and long `assoc` chains out of loops,
  use `#:declarative?` modules and compiled `.go` files at startup, and reach
  for `statprof` instead of guessing where the time goes.
- A shortcut that buys speed costs clarity; it gets a measurement and a
  `shortcut:` comment saying what it costs and when to revisit it.
- Coverage instrumentation is slow by design: iterate without it, and measure
  before finishing.
"
   "## Architecture decisions

- A decision that is expensive to reverse gets a short record: the context, the
  decision, the consequences, and the alternatives that lost.  A small decision
  belongs in the commit body instead.
- Two paragraphs beat a design document; record the choice while it is still a
  choice, not after it has become a fact.
- An accepted record is not rewritten.  Supersede it with a new one and link the
  two directions.
- The record lives next to its subject: the documentation for anything a user
  would notice, the release notes for the release-level result.
- Changes to the public API, a file format, the pipeline or the licence get this
  treatment at a minimum in the commit body.
"
   "## Semantic versioning

- The project follows SemVer 2.0.0 for its public API: the exported functions,
  the CLI flags and environment variables, and the shape of its file formats.
- A breaking change bumps MAJOR, a new feature MINOR, a fix PATCH.  A new export
  is MINOR; removing or changing one is MAJOR.
- One version string, named everywhere it appears: the source, the build
  recipes, the manual page and the packaging.
- A release is a dated release-notes section, an annotated `vX.Y.Z` tag on the
  release commit, and a packaging checksum updated afterwards from the published
  archive.
"
   "## Conventional commits

- `type(scope): summary`, imperative, lower case, no full stop, about seventy
  characters.
- Types in use: `feat`, `fix`, `perf`, `refactor`, `test`, `docs`, `build`, `ci`,
  `chore`.  A `!` after the type or a `BREAKING CHANGE:` footer marks a MAJOR
  change, and says what breaks.
- The subject says what changed.  The body says why, and what was rejected.
- One logical change per commit: a refactor and a fix travel apart, so either
  can be reverted alone.
- Run the full validation task before committing, and never commit a red suite
  without saying so in the message.
- Reference the issue in the footer - `Closes #12` - not in the subject.
"
   "## Functional programming and immutability

- Pure functions in the core, effects at the edges.  Whatever touches the file
  system or the clock sits at the edge; the core does not.
- Prefer `let` and new values to `set!`.  Build results with `map`, `filter`,
  `fold` and named `let`, not with index loops that push into a list.
- A record is a value: construct a new one instead of mutating a shared one, and
  pass configuration as arguments or parameters rather than as globals.
- Handle an exception at the boundary: catch it there, turn it into a result
  record, and let the caller decide what it means.
- A function that both computes and prints is two functions.
- Temporary effects - a changed directory, a bound environment variable - go
  through `dynamic-wind`.
- Prefer the expression style: `if` and `cond` that return a value, not a branch
  that assigns one.
"
   "## Do not reinvent the wheel

- Guile's standard library first: `(ice-9 ...)` for the runtime, `(srfi srfi-1)`
  for lists, `(srfi srfi-9)` for records, `(srfi srfi-13)` for strings, `(json)`
  for JSON.  The project already depends on all of them.
- Then this codebase: read the existing modules before writing a helper, and use
  the one that is nearly right instead of adding a second one.
- A new dependency needs a reason the standard library cannot meet, a licence
  the project can carry, and a paragraph in the commit body.
- Prefer deleting a special case to writing code that handles it.
- The best diff removes lines and keeps the behaviour; the second best is a
  small diff that is obvious a year later.
"))

(define (slurp path)
  "Return the whole of @var{path} as a string."
  (call-with-input-file path
                        (lambda (port)
                          (let loop ((lines '())
                                     (line (read-line port)))
                            (if (eof-object? line)
                              (string-concatenate-reverse lines)
                              (loop (cons (string-append line "\n") lines)
                                    (read-line port)))))))

(define (fetch-skill name repository commit path)
  "Download one skill pinned at @var{commit}, into the reports tree.

  Returns the skill's text."
  (let ((target (~ "~a/~a.md" agent-skills-dir name))
        (url (~ "https://raw.githubusercontent.com/~a/~a/~a"
                repository commit path)))
    ((@ (maak maak) run) (list "curl" "--fail" "--silent" "--show-error" "--location"
                               "--output" target url)
     #:verbose? #t)
    (slurp target)))

(define (agents)
  "Regenerate AGENTS.md from the pinned skills and the practices."
  ((@ (maak maak) run) (list "mkdir" "-p" agent-skills-dir))
  ;; Every download happens before the file is opened, so a fetch that fails
  ;; leaves the previous AGENTS.md in place rather than a half-written one.
  (let ((skills (map (lambda (skill)
                       (append skill
                               (list (fetch-skill (list-ref skill 0)
                                                  (list-ref skill 1)
                                                  (list-ref skill 2)
                                                  (list-ref skill 3)))))
                     agent-skills)))
    (call-with-output-file "AGENTS.md"
                           (lambda (port)
                             (display agents-header port)
                             (for-each (lambda (skill)
                                         (format port
                                                 "~%## ~a~%~%`~a` at `~a`, `~a`, ~a licensed.~%~%"
                                                 (list-ref skill 0)
                                                 (list-ref skill 1)
                                                 (list-ref skill 2)
                                                 (list-ref skill 3)
                                                 (list-ref skill 4))
                                         (display (list-ref skill 5) port))
                                       skills)
                             (for-each (lambda (practice)
                                         (newline port)
                                         (display practice port))
                                       agent-practices)))))

;; ====== Releases ======
;;
;; One ritual, the same in every repository that keeps this block:
;;
;;   maak version        the version this checkout would be released as
;;   maak version-check  do the files that name the version name the same one?
;;   maak sync-version   write the version source's version into its copies
;;   maak release [X.Y.Z] [NOTES]
;;                       the whole ritual: the copies, the notes, the gate, the
;;                       commit, the tag, the push, and the release on the forge
;;
;; The version is written by hand once, in the version source.  Every other
;; place that cannot read it carries a copy, found by a regular expression
;; rather than by a line number, and only the captured span is ever rewritten,
;; so each file keeps its own wording, quoting and alignment.  A pattern that
;; stops matching is reported instead of silently checking nothing.
;;
;; The tasks are `version', `version-check', `sync-version' and `release'; the
;; procedures they are made of are hidden from the listings.

;; ---- What this repository calls things ------------------------------------

(define package-name "lambdock")

;; The file the version is written by hand in, and the pattern that finds it
;; there -- the first group is the version.  #f when the repository keeps no
;; version of its own; then the newest tag is the version and `maak release
;; X.Y.Z' is how it moves.
(define version-source "package.nix")
(define version-source-pattern
  "version[ \\t]*=[ \\t]*\"([0-9]+\\.[0-9]+\\.[0-9]+)\"")

;; Every other file that carries the version, and the pattern that finds it
;; there.  The first group of each pattern is the version.
(define version-copies
  '(
    ("data/org.jointhefreeworld.lambdock.metainfo.xml" . "<release version=\"([0-9]+\\.[0-9]+\\.[0-9]+)\"")
    ("packaging/arch/PKGBUILD" . "pkgver=([0-9]+\\.[0-9]+\\.[0-9]+)")
    ("packaging/opensuse/lambdock.spec" . "Version:[ \\t]+([0-9]+\\.[0-9]+\\.[0-9]+)")
    ("packaging/voidlinux/template" . "version=([0-9]+\\.[0-9]+\\.[0-9]+)")
    ("rust/Cargo.toml" . "\\[package\\][^[]*version = \"([0-9]+\\.[0-9]+\\.[0-9]+)\"")))

;; The file the release notes are kept in, the level its release headings are
;; written at, and the heading its notes sit under.  #f when the repository
;; keeps no notes of its own.
(define changelog-file "NEWS.org")
(define changelog-level "**")

;; The Debian changelog and the distribution recipe whose %changelog is a list
;; of releases.  #f where the repository has neither.
(define debian-changelog-file "packaging/debian/changelog")
(define spec-file "packaging/opensuse/lambdock.spec")

;; What has to pass before the release commit is made, as tasks of this file.
(define release-gate '("test"))

;; #t when the tag workflow publishes the release itself, with the artefacts
;; that repository ships; #f when `maak release' opens it on the forge.
(define release-by-workflow? #f)

;; Files whose *name* carries the version -- a badge that shows it, a formula
;; that is matched by it -- are listed here as the directory they live in and
;; the prefix their name carries, and `sync-version' renames them: rewriting the
;; references without renaming the file would leave a link to nothing.
(define version-paths '())

;; A file that records the version and has to be regenerated rather than
;; written -- a lock file naming the package's own version -- is refreshed by
;; this command once the copies are written.  `()' where there is none.
(define version-refresh '("cargo" "update" "--workspace" "--offline" "--manifest-path" "rust/Cargo.toml"))

;; The library's own helpers, bound under names of this block's making: a
;; repository is free to name a task `run' or `git', and such a task would
;; otherwise be what this ritual called.
(define release-run (@ (maak maak) run))
(define release-capture (@ (maak maak) capture))
(define release-read (@ (maak maak) read-file))
(define release-write (@ (maak maak) write-file))
(define release-move (@ (maak maak) mv))
(define release-git (@ (maak maak) git))
(define release-git-output (@ (maak maak) git-output))
(define release-git-tags (@ (maak maak) git-tags))
(define release-git-tag (@ (maak maak) git-tag))
(define release-git-describe-tag (@ (maak maak) git-describe-tag))
(define release-git-dirty? (@ (maak maak) git-dirty?))

;; ---- Reading and writing the version --------------------------------------

(define (release-text file)
  "Return the whole of FILE, or #f when the checkout does not keep it."
  (and file (file-exists? file) (release-read file)))

(define (release-match pattern text)
  "Return the version PATTERN finds in TEXT, or #f."
  (let ((found (and text (string-match pattern text))))
    (and found (match:substring found 1))))

(define (release-rewrite pattern text version)
  "Return TEXT with the span PATTERN captures replaced by VERSION."
  (regexp-substitute/global
   #f pattern text 'pre
   (lambda (match)
     (regexp-substitute/global #f "[0-9]+\\.[0-9]+\\.[0-9]+"
                               (match:substring match 0)
                               'pre version 'post))
   'post))

(define (release-version)
  "Return the version this checkout would be released as.

The version source answers, and a repository that keeps none is released as
the newest tag says."
  (or (release-match version-source-pattern (release-text version-source))
      (let ((tag (release-git-describe-tag)))
        (if (and tag (not (string=? tag "")))
            (let ((bare (if (string-prefix? "v" tag)
                            (substring tag 1)
                            tag)))
              (if (release-match "([0-9]+\\.[0-9]+\\.[0-9]+)" bare)
                  (release-match "([0-9]+\\.[0-9]+\\.[0-9]+)" bare)
                  (task-error "release: the newest tag (~a) names no version"
                              #:args (list tag)
                              #:hint "Name the version source, or tag a version.")))
            (task-error "release: this checkout names no version"
                        #:hint "Write one in the version source, or tag one.")))))

(define (release-disagreements version)
  "Return the copies that do not say VERSION, as (FILE . WHAT IT SAYS)."
  (let loop ((sites version-copies) (found '()))
    (if (null? sites)
        (reverse found)
        (let* ((site (car sites))
               (file (car site))
               (text (release-text file))
               (said (release-match (cdr site) text)))
          (cond ((not text)
                 (loop (cdr sites)
                       (cons (cons file "is not in the working tree") found)))
                ((not said)
                 (loop (cdr sites)
                       (cons (cons file "has no version this task can find")
                             found)))
                ((string=? said version) (loop (cdr sites) found))
                (else (loop (cdr sites) (cons (cons file said) found))))))))

(define (release-rename-in dir prefix names version)
  "Rename the NAMES under DIR that carry PREFIX and another version."
  (let loop ((names names) (renamed '()))
    (if (null? names)
        renamed
        (let* ((name (car names))
               (wanted (~ "^~a([0-9]+\\.[0-9]+\\.[0-9]+)" (regexp-quote prefix)))
               (found (string-match wanted name)))
          (if (and found (not (string=? (match:substring found 1) version)))
              (let* ((start (match:start found 1))
                     (end (match:end found 1))
                     (target (~ "~a~a~a"
                                (substring name 0 start)
                                version
                                (substring name end))))
                (release-move (~ "~a/~a" dir name) (~ "~a/~a" dir target))
                (loop (cdr names)
                      (cons (cons (~ "~a/~a" dir name) (~ "~a/~a" dir target))
                            renamed)))
              (loop (cdr names) renamed))))))

(define (release-rename! version)
  "Rename every file whose name carries another version, and return the pairs.

A missing directory is not an error: a project that keeps no badge keeps no
directory either, and a checkout is allowed to be a source tarball."
  (let loop ((places version-paths) (renamed '()))
    (if (null? places)
        (reverse renamed)
        (let* ((place (car places))
               (dir (car place))
               (prefix (cdr place))
               (names (if (file-exists? dir)
                          (string-split
                           (string-trim-both (release-capture (~ "ls -1 ~a" dir)))
                           #\newline)
                          '())))
          (loop (cdr places)
                (append (reverse (release-rename-in dir prefix names version))
                        renamed))))))

(define (release-stale-names version)
  "Return the files whose name carries a version other than VERSION."
  (let loop ((places version-paths) (stale '()))
    (if (null? places)
        (reverse stale)
        (let* ((place (car places))
               (dir (car place))
               (prefix (cdr place))
               (names (if (file-exists? dir)
                          (string-split
                           (string-trim-both (release-capture (~ "ls -1 ~a" dir)))
                           #\newline)
                          '())))
          (loop (cdr places)
                (append (reverse
                         (release-stale-in dir prefix names version))
                        stale))))))

(define (release-stale-in dir prefix names version)
  "Return the NAMES under DIR whose PREFIX is followed by another version."
  (let loop ((names names) (stale '()))
    (if (null? names)
        stale
        (let* ((name (car names))
               (wanted (~ "^~a([0-9]+\\.[0-9]+\\.[0-9]+)" (regexp-quote prefix)))
               (found (string-match wanted name)))
          (if (and found
                   (not (string=? (match:substring found 1) version)))
              (loop (cdr names) (cons (~ "~a/~a" dir name) stale))
              (loop (cdr names) stale))))))

(define (release-sync! version)
  "Write VERSION into every copy, and return the files that changed."
  (let loop ((sites version-copies) (changed '()))
    (if (null? sites)
        (reverse changed)
        (let* ((site (car sites))
               (file (car site))
               (text (release-text file)))
          (if (not text)
              (loop (cdr sites) changed)
              (let ((rewritten (release-rewrite (cdr site) text version)))
                (if (string=? text rewritten)
                    (loop (cdr sites) changed)
                    (begin
                      (release-write file rewritten)
                      (loop (cdr sites) (cons file changed))))))))))

;; ---- The words a release carries ------------------------------------------

(define (release-refresh!)
  "Regenerate the files that record the version rather than carry a copy."
  (unless (null? version-refresh)
    (release-run version-refresh #:verbose? #t)))

(define (release-indent text)
  "Return TEXT as the body of an Org bullet, its later lines indented."
  (let ((lines (string-split (string-trim-both text) #\newline)))
    (string-join
     (cons (car lines) (map (lambda (line) (~ "  ~a" line)) (cdr lines)))
     "\n")))

(define (release-day) (string-trim-both (release-capture "date +%Y-%m-%d")))

(define (release-stamp) (string-trim-both (release-capture "date -R")))

(define (release-maintainer)
  "Return the name and address a changelog entry is signed with."
  (~ "~a <~a>"
     (string-trim-both (release-git-output (list "config" "user.name")))
     (string-trim-both (release-git-output (list "config" "user.email")))))

(define (release-changelog-heading text)
  "Return the match of the first release heading in TEXT, or #f.

A release heading is `** v1.2.3' -- the level this file says its releases are
written at, and a version that may carry the `v' the file gives it.  It is
found by walking the matches rather than by anchoring with `^', which this
regexp engine reads as the start of the whole string rather than of a line."
  (let ((pattern (~ "~a(v?)([0-9]+\\.[0-9]+\\.[0-9]+)"
                    (regexp-quote (string-append changelog-level " ")))))
    (let loop ((offset 0))
      (let ((found (string-match pattern text offset)))
        (cond ((not found) #f)
              ((or (= (match:start found) 0)
                   (char=? (string-ref text (1- (match:start found))) #\newline))
               found)
              (else (loop (+ 1 (match:start found)))))))))

(define (release-changelog! version notes)
  "Write the entry for VERSION into the changelog, where the releases begin.

Returns the file when it changed, and #f when the repository keeps no notes or
the entry was already there."
  (let ((text (release-text changelog-file)))
    (if (not text)
        #f
        (let* ((heading (release-changelog-heading text))
               (prefix (if heading (match:substring heading 1) ""))
               (wanted (~ "~a ~a~a" changelog-level prefix version))
               (entry (~ "~a ~a~a (~a)\n\n~a* Changed\n\n- ~a\n\n"
                         changelog-level prefix version (release-day)
                         changelog-level (release-indent notes))))
          (if (string-contains text wanted)
              #f
              (if heading
                  (begin
                    (release-write changelog-file
                                   (~ "~a~a~a"
                                      (substring text 0 (match:start heading))
                                      entry
                                      (substring text (match:start heading))))
                    changelog-file)
                  (task-error "release: ~a has no release heading this task can find"
                              #:args (list changelog-file)
                              #:hint "Write one as (** v0.0.1 (2026-01-01)).")))))))

(define (release-debian! version notes)
  "Write the Debian changelog entry for VERSION, signed and dated today."
  (let ((text (release-text debian-changelog-file)))
    (and text
         (let* ((package (or (release-match "^(\\S+) \\(" text) package-name))
                (entry (~ "~a (~a-1) unstable; urgency=medium\n\n  * ~a\n\n -- ~a  ~a\n\n"
                          package version (release-indent notes)
                          (release-maintainer) (release-stamp))))
           (release-write debian-changelog-file (~ "~a~a" entry text))
           debian-changelog-file))))

(define (release-spec! version notes)
  "Write the %changelog entry for VERSION into the distribution recipe."
  (let ((text (release-text spec-file))
        ;; The recipe's dates are read in the C locale whatever the machine
        ;; says, so `rpm -q --changelog' reads the same everywhere.
        (stamp (string-trim-both (release-capture "LC_ALL=C date +'%a %b %d %Y'"))))
    (and text (string-contains text "%changelog")
         (let* ((at (+ (string-contains text "%changelog")
                       (string-length "%changelog")))
                (entry (~ "\n* ~a ~a - ~a\n- ~a"
                          stamp (release-maintainer) version
                          (release-indent notes))))
           (release-write spec-file (~ "~a~a~a"
                                    (substring text 0 at)
                                    entry
                                    (substring text at)))
           spec-file))))

(define (release-notes-text version notes)
  "Return the release notes for VERSION, read from a file when NOTES names one."
  (let ((notes (and notes (string-trim-both notes))))
    (cond ((not notes) "A version bump; nothing else changed.")
          ((file-exists? notes) (string-trim-both (read-file notes)))
          (else notes))))

(define (release-body version notes)
  "Return the body the release is published with.

A repository that keeps no notes file has none to point at, so the sentence
says what that checkout does instead of describing one it does not have."
  (~ "## Changed\n\n- ~a\n\n## Notes\n\n~a ~a: ~a\n"
     (release-indent notes) package-name version
     (if changelog-file
         "the notes are the changelog's, and the tag is on the commit that wrote them."
         "no tracked file carries the version, so the tag is the version and this release is its record.")))

;; ---- The gate, the commit, the tag, the push, the release -----------------

(define (release-gate!)
  "Run every task the release has to pass, in the order they are named."
  (for-each (lambda (task) (release-run (list "maak" task) #:verbose? #t))
            release-gate))

(define (release-commit! version notes)
  "Commit the release VERSION, and return what was committed.

A repository whose version lives in the tag has nothing to write into the tree,
and the release commit is still the record the tag points at, so it is allowed
to be empty."
  (let ((message (~ "chore: Release v~a\n\nWrite ~a into the files that carry the version, and the notes\nthat say what the release is.\n\n~a"
                    version version notes)))
    (release-git (list "commit" "--allow-empty" "--all" "-m" message) #:verbose? #t)
    message))

(define (release-tag! version)
  "Tag the release commit, and return the tag."
  (let ((tag (~ "v~a" version)))
    (if (member tag (release-git-tags))
        (task-error "release: ~a is already a tag; bump the version first"
                    #:args (list tag)
                    #:hint "Write the next version into the version source.")
        (begin
          (release-git-tag tag #:message (~ "~a ~a" package-name version))
          tag))))

(define (release-publish! version notes)
  "Push the release, and open it on the forge unless the tag workflow does."
  (let* ((tag (~ "v~a" version))
         (branch (string-trim-both
                  (release-git-output (list "rev-parse" "--abbrev-ref" "HEAD")))))
    (release-git (list "push" "origin" branch) #:verbose? #t)
    (release-git (list "push" "origin" tag) #:verbose? #t)
    (if release-by-workflow?
        (log-info "Tagged ~a; the tag workflow publishes the release." tag)
        (begin
          (release-run (list "gh" "release" "create" tag
                     "--title" (~ "~a ~a" package-name version)
                     "--notes" (release-body version notes))
               #:verbose? #t)
          (log-info "Released ~a ~a." package-name version)))))

;; ---- The tasks ------------------------------------------------------------

(define (version)
  "Print the version this checkout would be released as."
  (log-info "~a ~a" package-name (release-version)))

(define (version-check)
  "Check that every file that names the version names the same one.

This is the reading half of `sync-version', and what a pipeline runs: a copy
that drifted is a release that would ship two answers to what it is."
  (let* ((version (release-version))
         (wrong (append (release-disagreements version)
                        (map (lambda (file)
                               (cons file "is named for another version"))
                             (release-stale-names version)))))
    (if (null? wrong)
        (log-info "Every file that names the version says ~a~a."
                  version
                  (if (null? version-copies)
                      ""
                      (~ " (~a file~a)"
                         (length version-copies)
                         (if (= 1 (length version-copies)) "" "s"))))
        (begin
          (for-each (lambda (each)
                      (log-error "~a says ~a" (car each) (cdr each)))
                    wrong)
          (task-error "version-check: ~a file(s) disagree with ~a"
                      #:args (list (length wrong) version)
                      #:hint "Run `maak sync-version' to write the copies.")))))

(define (sync-version)
  "Write the version source's version into every file that carries a copy."
  (let* ((version (release-version))
         (changed (release-sync! version))
         (renamed (begin (release-refresh!) (release-rename! version))))
    (when (null? changed)
      (log-info "Every copy already says ~a." version))
    (for-each (lambda (file) (log-info "Wrote ~a into ~a." version file))
              changed)
    (for-each (lambda (pair)
                (log-info "Renamed ~a to ~a." (car pair) (cdr pair)))
              renamed)))

(define* (release #:optional version notes)
  "Cut a release: the copies, the notes, the gate, the commit, the tag, the push.

With VERSION, the version moves to it first -- written into the version source
-- and without one the version already written is released.  NOTES is what the
release says about itself: a sentence, or the name of a file that holds it.
They go into the changelog, the Debian changelog, the distribution recipe, and
the release on the forge.

The worktree has to be clean before this runs, so that the release commit is
the release and not everything a reader had in progress.  A version whose tag
already exists is refused rather than retagged, and a release whose gate fails
is not committed at all."
  (when (release-git-dirty?)
    (task-error "release: the worktree is not clean"
                #:hint "Commit or stash what is in progress, then run it again."))
  (let* ((version (if version
                      (begin
                        (unless (release-match "^([0-9]+\\.[0-9]+\\.[0-9]+)$" version)
                          (task-error "release: ~a does not look like a version"
                                      #:args (list version)
                                      #:hint "Name one as X.Y.Z."))
                        (when version-source
                          (let ((text (release-text version-source)))
                            (unless text
                              (task-error "release: no ~a in the working tree"
                                          #:args (list version-source)))
                            (release-write version-source
                                        (release-rewrite version-source-pattern
                                                         text version))))
                        version)
                      (release-version)))
         (tag (~ "v~a" version))
         (notes (release-notes-text version notes)))
    (when (member tag (release-git-tags))
      (task-error "release: ~a is already a tag; bump the version first"
                  #:args (list tag)
                  #:hint "Run `maak release X.Y.Z' with the next version."))
    (log-info "Releasing ~a ~a." package-name version)
    (release-sync! version)
    (release-refresh!)
    (release-rename! version)
    (release-changelog! version notes)
    (release-debian! version notes)
    (release-spec! version notes)
    (let ((wrong (release-disagreements version)))
      (unless (null? wrong)
        (for-each (lambda (each) (log-error "~a says ~a" (car each) (cdr each)))
                  wrong)
        (task-error "release: the copies do not agree on ~a" #:args (list version))))
    (release-gate!)
    (release-commit! version notes)
    (release-tag! version)
    (release-publish! version notes)))

;; The procedures above are what the tasks are made of, not tasks of their own:
;; the module's export list names the four tasks a project runs, and maak reads
;; the task list from it.
