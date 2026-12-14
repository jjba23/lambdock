;;; lambdock -- hyper-hackable desktop dock for Wayland
;;;
;;; SPDX-License-Identifier: MIT
;;; Copyright © Josep Bigorra <jjbigorra@gmail.com>

;;; Pure Guile unit tests for the embedded Scheme engine. These run without a
;;; display server and without the C runtime: they load the real modules from
;;; scheme/lambdock and assert their behaviour directly. Exit code is 0 on
;;; success and 1 when any assertion fails (Meson reports 77 as "skipped").

(use-modules (ice-9 format)
             (ice-9 regex)
             (srfi srfi-1)
             (lambdock state)
             (lambdock items)
             (lambdock presets)
             (lambdock loader)
             (lambdock prefs)
             (lambdock core))

;; =============================================================================
;; Tiny TAP-ish assertion framework
;; =============================================================================

(define %total 0)
(define %failed 0)

(define (record name ok detail)
  (set! %total (+ %total 1))
  (if ok
      (format #t "ok ~a - ~a\n" %total name)
      (begin
        (set! %failed (+ %failed 1))
        (format (current-error-port)
                "not ok ~a - ~a :: ~a\n" %total name detail))))

(define (check name ok)
  (record name (and ok #t) (format #f "expected a truthy value, got ~s" ok)))

(define (check-not name ok)
  (record name (not ok) (format #f "expected #f, got ~s" ok)))

(define (check-equal name expected actual)
  (record name (equal? expected actual)
          (format #f "expected ~s but got ~s" expected actual)))

(define (check-string name text)
  (record name (and (string? text) (> (string-length text) 0))
          (format #f "expected a non-empty string, got ~s" text)))

(define (check-matches name pattern text)
  (record name (and (string? text) (string-match pattern text) #t)
          (format #f "expected a string matching ~s, got ~s" pattern text)))

(define (check-throws name thunk)
  (record name
          (catch #t (lambda () (thunk) #f) (lambda _ #t))
          "expected an exception that was not raised"))

;; =============================================================================
;; Helpers
;; =============================================================================

(define %tmp-root
  (let ((dir (format #f "/tmp/lambdock-scheme-tests-~a" (getpid))))
    (catch #t (lambda () (mkdir dir)) (lambda _ #f))
    dir))

(define (tmp-path name)
  (format #f "~a/~a" %tmp-root name))

(define (write-file path contents)
  (call-with-output-file path
    (lambda (port) (display contents port))))

(define (set-env name value)
  "Sets NAME to VALUE, or unsets it entirely when VALUE is #f."
  (if value (setenv name value) (unsetenv name)))

;; Dock layout overrides live under XDG_STATE_HOME. Point it at the throwaway
;; test root so the developer's real overrides can never leak into the tests.
(setenv "XDG_STATE_HOME" (tmp-path "state"))

(define (with-env bindings thunk)
  "Runs THUNK with an environment overlay, restoring the previous values."
  (let ((saved (map (lambda (b) (cons (car b) (getenv (car b)))) bindings)))
    (for-each (lambda (b) (set-env (car b) (cdr b))) bindings)
    (dynamic-wind
      (lambda () #t)
      thunk
      (lambda ()
        (for-each (lambda (s) (set-env (car s) (cdr s))) saved)))))

;; =============================================================================
;; (lambdock core) — init-dock! fallback configuration
;; =============================================================================
;; This MUST run first: it asserts the "no items registered yet" fallback,
;; which only holds while the global config table is still empty.

(setenv "HOME" %tmp-root)
(setenv "XDG_CONFIG_HOME" %tmp-root) ; no lambdock/settings.scm inside

(init-dock!)
(check "init-dock! registers a fallback config when items are empty"
       (not (null? (get-dock-items))))
(check-equal "fallback config uses bottom position"
             'bottom (get-dock-position))
(check-equal "fallback config icon size is 48"
             48 (get-dock-icon-size))
(check-equal "fallback config item spacing is the Platinum-like 4px"
             4 (get-dock-item-spacing))
(check-equal "fallback config is not auto-hiding"
             #f (get-dock-auto-hide?))
(check-equal "fallback config hides 350 ms after the pointer leaves"
             350 (get-dock-autohide-delay))
(check-equal "fallback config mode is 'dock"
             'dock (get-dock-mode))
(check-equal "fallback config does not show window titles"
             #f (get-dock-show-window-titles?))
(check-equal "fallback config magnifies with the fisheye"
             'fisheye (get-dock-hover-style))

;; =============================================================================
;; (lambdock loader) — config path resolution
;; =============================================================================

(with-env `(("XDG_CONFIG_HOME" . "/xdg") ("HOME" . "/home/tester"))
  (lambda ()
    (check-equal "get-config-path honours XDG_CONFIG_HOME"
                 "/xdg/lambdock/settings.scm" (get-config-path))))

(with-env `(("XDG_CONFIG_HOME" . "") ("HOME" . "/home/tester"))
  (lambda ()
    (check-equal "get-config-path falls back to HOME"
                 "/home/tester/.config/lambdock/settings.scm"
                 (get-config-path))))

(with-env `(("XDG_CONFIG_HOME" . "") ("HOME" . #f))
  (lambda ()
    (check-not "get-config-path returns #f without HOME or XDG_CONFIG_HOME"
               (get-config-path))))

;; resolve-dock-configuration: missing files yield an empty alist
(check-equal "resolve-dock-configuration on a missing file yields '()"
             '() (resolve-dock-configuration (tmp-path "does-not-exist.scm")))
(check-equal "resolve-dock-configuration on #f yields '()"
             '() (resolve-dock-configuration #f))

;; resolve-dock-configuration: a real settings file is evaluated in isolation
(define %settings-file (tmp-path "settings.scm"))
(write-file %settings-file
            "(define dock-position 'top)
(define dock-icon-size 72)
(define dock-theme 'ambiance)
(define dock-auto-hide? #t)
(define dock-monitor \"DP-1\")
(define dock-mode 'taskbar)
(define dock-show-window-titles? #t)
(define dock-item-spacing 9)
(define dock-items (list (app-item #:name \"Terminal\"
                                   #:icon \"Alacritty\"
                                   #:exec \"alacritty\")))
")

(define %extracted (resolve-dock-configuration %settings-file))
(check "resolve-dock-configuration extracts keys from a settings file"
       (pair? %extracted))
(check-equal "extracted dock-position is 'top"
             'top (assq-ref %extracted 'dock-position))
(check-equal "extracted dock-icon-size is 72"
             72 (assq-ref %extracted 'dock-icon-size))
(check-equal "extracted dock-theme is 'ambiance"
             'ambiance (assq-ref %extracted 'dock-theme))
(check-equal "extracted dock-auto-hide? is #t"
             #t (assq-ref %extracted 'dock-auto-hide?))
(check-equal "extracted dock-monitor is DP-1"
             "DP-1" (assq-ref %extracted 'dock-monitor))
(check-equal "extracted dock-mode is 'taskbar"
             'taskbar (assq-ref %extracted 'dock-mode))
(check-equal "extracted dock-show-window-titles? is #t"
             #t (assq-ref %extracted 'dock-show-window-titles?))
(check-equal "extracted dock-item-spacing is 9"
             9 (assq-ref %extracted 'dock-item-spacing))
(check-equal "extracted one dock item"
             1 (length (assq-ref %extracted 'dock-items)))

;; =============================================================================
;; (lambdock state) — configure-dock! getters and setters
;; =============================================================================

;; A settings file names the hover animation like any other setting, and the old
;; boolean still turns the magnification off on its own.
(define %hover-style-file (tmp-path "hover-style.scm"))
(write-file %hover-style-file "(define dock-hover-style 'spotlight)\n")
(load-dock-config! %hover-style-file)
(check-equal "the loader reads dock-hover-style"
             'spotlight (get-dock-hover-style %hover-style-file))
(write-file %hover-style-file "(define dock-hover-animate? #f)\n")
(load-dock-config! %hover-style-file)
(check-equal "dock-hover-animate? #f still turns the magnification off"
             'none (get-dock-hover-style %hover-style-file))
(write-file %hover-style-file "(define hover-style 'swell)\n")
(load-dock-config! %hover-style-file)
(check-equal "the loader takes the unprefixed spelling too"
             'swell (get-dock-hover-style %hover-style-file))

(define %cfg-path (tmp-path "dock/settings.scm"))
(configure-dock! #:config-path %cfg-path
                 #:position 'left
                 #:icon-size 64
                 #:item-spacing 12
                 #:theme 'frost
                 #:monitor 'HDMI-1
                 #:items (list (app-item #:name "A" #:icon "a" #:exec "a"))
                 #:auto-hide? #t
                 #:autohide-delay 120
                 #:show-when-clear? #f
                 #:exclude-apps '("daemon" "tracker")
                 #:enable-repl? #t
                 #:repl-socket-path "/tmp/x.sock"
                 #:hover-animate? #f
                 #:track-windows? #f
                 #:mode 'taskbar
                 #:show-window-titles? #t
                 #:shelf-tilt 12
                 #:shelf-margin -18
                 #:reflection 0.4
                 #:launchpad-icon-size 96
                 #:launchpad-columns 6
                 #:launchpad-blur? #t
                 #:reduce-motion? #t)

(check-equal "config record is retrievable by path key"
             'left (get-dock-position %cfg-path))
(check-equal "getters accept the config path argument"
             64 (get-dock-icon-size %cfg-path))
(check-equal "item-spacing getter"
             12 (get-dock-item-spacing %cfg-path))
(check-equal "theme getter returns the configured symbol"
             'frost (get-dock-theme %cfg-path))
(check-equal "monitor getter returns the configured value"
             'HDMI-1 (get-dock-monitor %cfg-path))
(check-equal "auto-hide? getter"
             #t (get-dock-auto-hide? %cfg-path))
(check-equal "autohide-delay getter"
             120 (get-dock-autohide-delay %cfg-path))
(check-equal "show-when-clear? getter"
             #f (get-dock-show-when-clear? %cfg-path))
(check-equal "enable-repl? getter"
             #t (get-dock-enable-repl? %cfg-path))
(check-equal "repl-socket-path getter"
             "/tmp/x.sock" (get-dock-repl-socket-path %cfg-path))
(check-equal "hover-animate? getter"
             #f (get-dock-hover-animate? %cfg-path))
(check-equal "track-windows? getter"
             #f (get-dock-track-windows? %cfg-path))
(check-equal "mode getter"
             'taskbar (get-dock-mode %cfg-path))
(check-equal "show-window-titles? getter"
             #t (get-dock-show-window-titles? %cfg-path))
(check-equal "shelf-tilt getter"
             12 (get-dock-shelf-tilt %cfg-path))
(check-equal "negative shelf-margin is kept as-is"
             -18 (get-dock-shelf-margin %cfg-path))
(check-equal "reflection getter"
             0.4 (get-dock-reflection %cfg-path))
(check-equal "launchpad icon size getter"
             96 (get-dock-launchpad-icon-size %cfg-path))
(check-equal "launchpad columns getter"
             6 (get-dock-launchpad-columns %cfg-path))
(check-equal "launchpad blur getter"
             #t (get-dock-launchpad-blur? %cfg-path))
(check-equal "reduce-motion? getter"
             #t (get-dock-reduce-motion? %cfg-path))
(check-equal "exclude-apps getter"
             '("daemon" "tracker") (get-dock-exclude-apps %cfg-path))

;; A path ending in settings.scm also refreshes the 'default key
(check-equal "default key mirrors a settings.scm config"
             'left (get-dock-position))
(check-equal "unknown keys fall back to the default record"
             'left (get-dock-position 'totally-unknown-key))

;; Setters mutate only the targeted config when given a key argument
(set-dock-position! 'right %cfg-path)
(check-equal "set-dock-position! updates the targeted config"
             'right (get-dock-position %cfg-path))

(set-dock-theme! 'nature %cfg-path)
(check-equal "set-dock-theme! updates the targeted config"
             'nature (get-dock-theme %cfg-path))

(set-dock-icon-size! 96 %cfg-path)
(check-equal "set-dock-icon-size! updates the targeted config"
             96 (get-dock-icon-size %cfg-path))

(set-dock-item-spacing! 2 %cfg-path)
(check-equal "set-dock-item-spacing! updates the targeted config"
             2 (get-dock-item-spacing %cfg-path))

(set-dock-auto-hide! #f %cfg-path)
(check-equal "set-dock-auto-hide! updates the targeted config"
             #f (get-dock-auto-hide? %cfg-path))

(set-dock-autohide-delay! 0 %cfg-path)
(check-equal "set-dock-autohide-delay! can make the dock hide at once"
             0 (get-dock-autohide-delay %cfg-path))
(set-dock-autohide-delay! 900 %cfg-path)
(check-equal "set-dock-autohide-delay! updates the targeted config"
             900 (get-dock-autohide-delay %cfg-path))

(set-dock-show-when-clear! #t %cfg-path)
(check-equal "set-dock-show-when-clear! updates the targeted config"
             #t (get-dock-show-when-clear? %cfg-path))

(set-dock-monitor! 'DP-3 %cfg-path)
(check-equal "set-dock-monitor! updates the targeted config"
             'DP-3 (get-dock-monitor %cfg-path))

(set-dock-hover-animate! #t %cfg-path)
(check-equal "set-dock-hover-animate! updates the targeted config"
             #t (get-dock-hover-animate? %cfg-path))

;; The hover is one setting with four answers: three curves and the off switch.
(check-equal "the default hover animation is the fisheye"
             'fisheye (get-dock-hover-style %cfg-path))
(set-dock-hover-style! 'spotlight %cfg-path)
(check-equal "set-dock-hover-style! updates the targeted config"
             'spotlight (get-dock-hover-style %cfg-path))
(set-dock-hover-style! 'swell %cfg-path)
(check-equal "a dock can swell a whole block of its row"
             'swell (get-dock-hover-style %cfg-path))
(set-dock-hover-style! 'bounce %cfg-path)
(check-equal "an unknown hover animation falls back to the fisheye"
             'fisheye (get-dock-hover-style %cfg-path))
(set-dock-hover-style! 'none %cfg-path)
(check-equal "'none turns the magnification off"
             #f (get-dock-hover-animate? %cfg-path))
(check-equal "a still dock reports no hover animation"
             'none (get-dock-hover-style %cfg-path))
(set-dock-hover-style! 'fisheye %cfg-path)
(check-equal "naming a curve turns the magnification back on"
             #t (get-dock-hover-animate? %cfg-path))

;; The two spellings of "off" are one answer in the record, so a settings file
;; that names the style says the same thing to the loader, the Preferences window
;; and the dock itself.
(define %hover-none-cfg (tmp-path "hover-none.scm"))
(configure-dock! #:config-path %hover-none-cfg #:hover-style 'none)
(check-equal "a 'none style is a dock that does not magnify"
             #f (get-dock-hover-animate? %hover-none-cfg))
(check-equal "and it reports no animation"
             'none (get-dock-hover-style %hover-none-cfg))

;; The boolean stops the magnification without forgetting the curve, so switching
;; it back on is not "back to the fisheye".
(set-dock-hover-style! 'swell %cfg-path)
(set-dock-hover-animate! #f %cfg-path)
(check-equal "the boolean off switch reports no animation"
             'none (get-dock-hover-style %cfg-path))
(set-dock-hover-animate! #t %cfg-path)
(check-equal "turning it back on returns the curve the dock had"
             'swell (get-dock-hover-style %cfg-path))

(set-dock-track-windows! #f %cfg-path)
(check-equal "set-dock-track-windows! updates the targeted config"
             #f (get-dock-track-windows? %cfg-path))

(set-dock-mode! 'dock %cfg-path)
(check-equal "set-dock-mode! updates the targeted config"
             'dock (get-dock-mode %cfg-path))

(set-dock-show-window-titles! #f %cfg-path)
(check-equal "set-dock-show-window-titles! updates the targeted config"
             #f (get-dock-show-window-titles? %cfg-path))

(set-dock-launchpad-icon-size! 120 %cfg-path)
(check-equal "set-dock-launchpad-icon-size! updates the targeted config"
             120 (get-dock-launchpad-icon-size %cfg-path))

(set-dock-launchpad-columns! 9 %cfg-path)
(check-equal "set-dock-launchpad-columns! updates the targeted config"
             9 (get-dock-launchpad-columns %cfg-path))

(set-dock-launchpad-blur! #f %cfg-path)
(check-equal "set-dock-launchpad-blur! updates the targeted config"
             #f (get-dock-launchpad-blur? %cfg-path))

(set-dock-reduce-motion! #t %cfg-path)
(check-equal "set-dock-reduce-motion! updates the targeted config"
             #t (get-dock-reduce-motion? %cfg-path))
(set-dock-reduce-motion! #f %cfg-path)
(check-equal "set-dock-reduce-motion! can be turned off again"
             #f (get-dock-reduce-motion? %cfg-path))

;; =============================================================================
;; (lambdock items) — record constructors and accessors
;; =============================================================================

(define %app (app-item #:name "Firefox" #:icon "firefox" #:exec "firefox %u"))
(check "app-item produces a dock item" (dock-item? %app))
(check-equal "app-item type is 'app" 'app (dock-item-type %app))
(check-equal "app-item name accessor" "Firefox" (dock-item-name %app))
(check-equal "app-item icon accessor" "firefox" (dock-item-icon %app))
(check-equal "app-item exec accessor" "firefox %u" (dock-item-exec %app))
(check-not "app-item has no poll function by default"
           (dock-item-poll-fn %app))
(check-equal "app-item poll interval defaults to 0"
             0 (dock-item-poll-interval %app))
(check-equal "app-item hover animation defaults to #t"
             #t (dock-item-hover-animate? %app))

(check-equal "app-item defaults name to Unknown when omitted"
             "Unknown" (dock-item-name (app-item)))
(check-equal "app-item defaults icon to a generic executable"
             "application-x-executable" (dock-item-icon (app-item)))
(check-equal "app-item honours hover-animate? #f"
             #f (dock-item-hover-animate? (app-item #:hover-animate? #f)))

(define %sep (separator-item))
(check-equal "separator-item type is 'separator"
             'separator (dock-item-type %sep))
(check-equal "separator-item name is empty" "" (dock-item-name %sep))
(check-not "separator-item never hover-animates"
           (dock-item-hover-animate? %sep))
(check-equal "separator-item dividers with the theme's plain line"
             'line (dock-item-style %sep))
(check-equal "separator-item takes the style the dock should draw"
             'groove (dock-item-style (separator-item #:style 'groove)))
(check-equal "a separator style nobody paints is the plain divider"
             'line (dock-item-style (separator-item #:style 'zigzag)))
(check-equal "every other item kind keeps the line style"
             'line (dock-item-style (app-item #:name "A")))

(define %dyn (dynamic-item #:name "Dyn" #:poll-fn (lambda () "x")))
(check-equal "dynamic-item type is 'dynamic"
             'dynamic (dock-item-type %dyn))
(check-equal "dynamic-item name accessor" "Dyn" (dock-item-name %dyn))
(check "dynamic-item keeps its poll function"
       (procedure? (dock-item-poll-fn %dyn)))
(check-equal "dynamic-item poll interval defaults to 2000"
             2000 (dock-item-poll-interval %dyn))
(check "dynamic-item poller returns the expected text"
       (equal? "x" ((dock-item-poll-fn %dyn))))

(define %dyn-custom (dynamic-item #:name "C" #:poll-interval 250
                                  #:hover-animate? #f))
(check-equal "dynamic-item honours a custom interval"
             250 (dock-item-poll-interval %dyn-custom))
(check-equal "dynamic-item honours hover-animate? #f"
             #f (dock-item-hover-animate? %dyn-custom))

;; =============================================================================
;; (lambdock items) — dynamic preset items
;; =============================================================================

(define %ram (ram-item))
(check-equal "ram-item is a dynamic item" 'dynamic (dock-item-type %ram))
(check-equal "ram-item is named RAM Usage" "RAM Usage" (dock-item-name %ram))
(check-equal "ram-item polls every 2000ms"
             2000 (dock-item-poll-interval %ram))
(check-not "ram-item disables hover animation"
           (dock-item-hover-animate? %ram))
(check "ram-item poll function is a procedure"
       (procedure? (dock-item-poll-fn %ram)))

(define %clock (clock-item))
(check-equal "clock-item is named Clock" "Clock" (dock-item-name %clock))
(check-equal "clock-item polls every 1000ms"
             1000 (dock-item-poll-interval %clock))

(define %cpu (cpu-item))
(check-equal "cpu-item is named CPU Usage" "CPU Usage" (dock-item-name %cpu))
(check-equal "cpu-item polls every 2000ms"
             2000 (dock-item-poll-interval %cpu))

(define %bat (battery-item))
(check-equal "battery-item is named Battery"
             "Battery" (dock-item-name %bat))
(check-equal "battery-item polls every 5000ms"
             5000 (dock-item-poll-interval %bat))
(check-equal "battery-item icon is battery"
             "battery" (dock-item-icon %bat))

(define %temp (cpu-temp-item))
(check-equal "cpu-temp-item is named CPU Temp"
             "CPU Temp" (dock-item-name %temp))
(check-equal "cpu-temp-item polls every 3000ms"
             3000 (dock-item-poll-interval %temp))

;; =============================================================================
;; (lambdock items) — poller output
;; =============================================================================

(check-string "get-clock-text returns a non-empty timestamp"
              (get-clock-text))
(check-matches "get-clock-text timestamp contains a time"
               "[0-9]" (get-clock-text))
(check-matches "get-used-ram-percent returns a RAM reading"
               "^RAM " (get-used-ram-percent))
(check-matches "get-battery-status returns a battery reading"
               "^(Bat N/A|[0-9]+%)" (get-battery-status))
(check-matches "get-cpu-temp returns a temperature reading"
               "^(Temp N/A|[0-9]+)" (get-cpu-temp))

;; get-cpu-percent is stateful: the first call has no baseline, and after a
;; short real interval the next call must produce a reading.
(check-string "get-cpu-percent first call returns a string"
              (get-cpu-percent))
(usleep 150000)
(check-matches "get-cpu-percent reports a percentage after a delta"
               "^CPU ([0-9]+%|N/A)" (get-cpu-percent))

;; The poller must never block the main thread: it used to sleep 100ms.
(let* ((t0 (get-internal-real-time))
       (_ (get-cpu-percent))
       (elapsed-ms (/ (* 1000 (- (get-internal-real-time) t0))
                      internal-time-units-per-second)))
  (check "get-cpu-percent does not block the caller"
         (< elapsed-ms 80)))

;; =============================================================================
;; (lambdock presets) — lookups
;; =============================================================================

(check-equal "preset-icon resolves a known key"
             "Alacritty" (preset-icon 'alacritty))
(check-equal "preset-icon resolves a browser key"
             "firefox" (preset-icon 'firefox))
(check-not "preset-icon returns #f for an unknown key"
           (preset-icon 'no-such-preset))
(check "preset-launcher resolves a known key"
       (dock-item? (preset-launcher 'alacritty)))
(check-equal "preset-launcher item carries the preset display name"
             "Terminal (Alacritty)" (dock-item-name (preset-launcher 'alacritty)))
(check-not "preset-launcher returns #f for an unknown key"
           (preset-launcher 'nope))

(check-equal "preset-launchers-for accepts variadic symbols"
             2 (length (preset-launchers-for 'alacritty 'firefox)))
(check-equal "preset-launchers-for accepts a single list"
             2 (length (preset-launchers-for '(alacritty firefox))))
(check-equal "preset-launchers-for drops unknown keys"
             1 (length (preset-launchers-for 'alacritty 'nope)))
(check-equal "preset-launchers-for on all-unknown keys yields '()"
             '() (preset-launchers-for 'nope 'nada))
(check-equal "preset-launchers-for preserves requested order"
             '("Terminal (Alacritty)" "Firefox")
             (map dock-item-name (preset-launchers-for 'alacritty 'firefox)))

;; =============================================================================
;; (lambdock core) — load-dock-config!
;; =============================================================================

(define %core-cfg (tmp-path "core.scm"))
(write-file %core-cfg
            "(define dock-position 'left)
(define dock-icon-size 40)
(define dock-theme 'ambiance)
(define dock-items (list (app-item #:name \"Core\"
                                   #:icon \"core\"
                                   #:exec \"core\")))
")

(load-dock-config! %core-cfg)
(check-equal "load-dock-config! registers position"
             'left (get-dock-position %core-cfg))
(check-equal "load-dock-config! registers icon size"
             40 (get-dock-icon-size %core-cfg))
(check-equal "load-dock-config! registers items"
             1 (length (get-dock-items %core-cfg)))
(check-equal "load-dock-config! registered item name"
             "Core" (dock-item-name (car (get-dock-items %core-cfg))))

;; load-dock-config! on a missing file must be a no-op (not an exception)
(load-dock-config! (tmp-path "missing.scm"))
(check-equal "load-dock-config! on a missing file leaves state intact"
             40 (get-dock-icon-size %core-cfg))

;; =============================================================================
;; Shelf parameters: no modes, no presets, just numbers
;; =============================================================================

;; Defaults describe the classic flat capsule.
(configure-dock! #:config-path 'shelf-defaults)
(check-equal "shelf defaults: tilt is 0 (flat)"
             0 (get-dock-shelf-tilt 'shelf-defaults))
(check-equal "shelf defaults: perspective"
             400 (get-dock-shelf-perspective 'shelf-defaults))
(check-equal "shelf defaults: margin is the capsule padding"
             24 (get-dock-shelf-margin 'shelf-defaults))
(check-equal "shelf defaults: no front glass"
             0 (get-dock-shelf-front 'shelf-defaults))
(check-equal "shelf defaults: reflections are off"
             0.0 (get-dock-reflection 'shelf-defaults))
(check-equal "shelf defaults: reflection intensity"
             0.55 (get-dock-reflection-intensity 'shelf-defaults))
(check-equal "shelf defaults: reflection blur"
             0.05 (get-dock-reflection-blur 'shelf-defaults))

;; Every knob is independent: a settings file can set any subset.
(define %shelf-cfg (tmp-path "shelf.scm"))
(write-file %shelf-cfg
            "(define dock-shelf-tilt 14)
(define dock-shelf-perspective 900)
(define dock-shelf-margin -22)
(define dock-shelf-front 18)
(define dock-reflection 0.5)
(define dock-reflection-intensity 0.4)
(define dock-reflection-blur 0.08)
")
(load-dock-config! %shelf-cfg)
(check-equal "tilt is read"
             14 (get-dock-shelf-tilt %shelf-cfg))
(check-equal "perspective is read"
             900 (get-dock-shelf-perspective %shelf-cfg))
(check-equal "a negative margin is read (icons overhang the shelf)"
             -22 (get-dock-shelf-margin %shelf-cfg))
(check-equal "front glass is read"
             18 (get-dock-shelf-front %shelf-cfg))
(check-equal "reflection band is read"
             0.5 (get-dock-reflection %shelf-cfg))
(check-equal "reflection intensity is read"
             0.4 (get-dock-reflection-intensity %shelf-cfg))
(check-equal "reflection blur is read"
             0.08 (get-dock-reflection-blur %shelf-cfg))

;; Unprefixed spellings work too, and unset knobs keep their default.
(define %partial-cfg (tmp-path "shelf-partial.scm"))
(write-file %partial-cfg
            "(define shelf-tilt 5)
(define shelf-front 12)
")
(load-dock-config! %partial-cfg)
(check-equal "unprefixed tilt is read"
             5 (get-dock-shelf-tilt %partial-cfg))
(check-equal "unprefixed front is read"
             12 (get-dock-shelf-front %partial-cfg))
(check-equal "unset margin keeps the default"
             24 (get-dock-shelf-margin %partial-cfg))
(check-equal "unset reflections stay off"
             0.0 (get-dock-reflection %partial-cfg))

;; Setters mutate only the targeted config.
(set-dock-shelf-tilt! 21 %shelf-cfg)
(check-equal "set-dock-shelf-tilt! updates the targeted config"
             21 (get-dock-shelf-tilt %shelf-cfg))
(set-dock-shelf-margin! -8 %shelf-cfg)
(check-equal "set-dock-shelf-margin! accepts negatives"
             -8 (get-dock-shelf-margin %shelf-cfg))
(set-dock-reflection! 0.75 %shelf-cfg)
(check-equal "set-dock-reflection! updates the targeted config"
             0.75 (get-dock-reflection %shelf-cfg))
(set-dock-shelf-front! 30 %shelf-cfg)
(check-equal "set-dock-shelf-front! updates the targeted config"
             30 (get-dock-shelf-front %shelf-cfg))


;; =============================================================================
;; Stacks, the launchpad and the dock layout overrides
;; =============================================================================

(define %stack (stack-item #:name "Downloads"
                           #:path "~/Downloads"
                           #:view-mode 'list))
(check-equal "stack-item creates a stack item"
             'stack (dock-item-type %stack))
(check-equal "stack-item keeps its folder"
             "~/Downloads" (dock-item-path %stack))
(check-equal "stack-item keeps its view mode"
             'list (dock-item-view-mode %stack))
(check-equal "stack-item defaults to the folder icon"
             "folder" (dock-item-icon %stack))
(check-equal "stacks are keyed by kind and name"
             "stack:Downloads" (dock-item-key %stack))

(check-equal "an unknown stack view mode falls back to grid"
             'grid (dock-item-view-mode (stack-item #:name "X"
                                                    #:view-mode 'carousel)))
(check-equal "the list view mode is accepted"
             'list (dock-item-view-mode (stack-item #:name "X"
                                                    #:view-mode 'list)))
(check-equal "the removed fan view mode falls back to grid"
             'grid (dock-item-view-mode (stack-item #:name "X"
                                                    #:view-mode 'fan)))

(define %launchpad (launchpad-item))
(check-equal "launchpad-item creates a launchpad"
             'launchpad (dock-item-type %launchpad))
(check-equal "launchpad items are keyed by kind and name"
             "launchpad:Launchpad" (dock-item-key %launchpad))
(check-equal "the launchpad defaults to the app grid icon"
             "view-app-grid-symbolic" (dock-item-icon %launchpad))

(define %trash (trash-item))
(check-equal "trash-item creates a trash item"
             'trash (dock-item-type %trash))
(check-equal "trash items are keyed by kind and name"
             "trash:Trash" (dock-item-key %trash))
(check-equal "the trash defaults to the empty trash icon"
             "user-trash" (dock-item-icon %trash))
(check-equal "trash-item takes a custom icon"
             "user-trash-symbolic"
             (dock-item-icon (trash-item #:icon "user-trash-symbolic")))
(check-equal "trash items do not animate at rest on request"
             #f (dock-item-hover-animate? (trash-item #:hover-animate? #f)))

;; Plain app items carry no folder and the default view mode.
(check-equal "app items have no folder"
             "" (dock-item-path (app-item #:name "A")))
(check-equal "app items use the grid view"
             'grid (dock-item-view-mode (app-item #:name "A")))
(check-equal "app item keys"
             "app:A" (dock-item-key (app-item #:name "A")))

;; --- layout overrides -------------------------------------------------------

(define %layout-cfg (tmp-path "layout/settings.scm"))
(define %layout-items
  (list (app-item #:name "A" #:icon "a-icon" #:exec "a")
        (app-item #:name "B" #:icon "b-icon" #:exec "b")
        (separator-item)
        (app-item #:name "C" #:icon "c-icon" #:exec "c")))

(configure-dock! #:config-path %layout-cfg #:items %layout-items)

(check-equal "the override file is named after the settings file"
             (string-append (tmp-path "state")
                            "/lambdock/layout-settings.scm")
             (dock-layout-path %layout-cfg))

(check-equal "without overrides the configured order is kept"
             '("app:A" "app:B" "separator:" "app:C")
             (map dock-item-key (get-dock-items %layout-cfg)))

;; Reordering: C first, then A. Items the order does not mention (including the
;; unnamed separator) keep their place after their predecessor.
(dock-layout-set-order! %layout-cfg (list "app:C" "app:A"))
(check-equal "set-order reorders and keeps separators in place"
             '("app:C" "app:A" "app:B" "separator:")
             (map dock-item-key (get-dock-items %layout-cfg)))

;; Removal.
(dock-layout-remove! %layout-cfg "app:B")
(check-equal "remove drops an item from the dock"
             '("app:C" "app:A" "separator:")
             (map dock-item-key (get-dock-items %layout-cfg)))

;; Addition.
(dock-layout-add! %layout-cfg "app" "D" "d-icon" "d --start" "")
(check-equal "add appends a droplet item"
             '("app:C" "app:A" "separator:" "app:D")
             (map dock-item-key (get-dock-items %layout-cfg)))
(check-equal "the added item keeps its icon and command"
             '("d-icon" "d --start")
             (let ((item (car (reverse (get-dock-items %layout-cfg)))))
               (list (dock-item-icon item) (dock-item-exec item))))

;; A dropped folder becomes a stack.
(dock-layout-add! %layout-cfg "stack" "Shots" "folder" "/tmp/shots" "list")
(check-equal "add remembers stack folders"
             "/tmp/shots"
             (let ((item (car (reverse (get-dock-items %layout-cfg)))))
               (dock-item-path item)))

;; Per-stack view modes are remembered too.
(dock-layout-set-view! %layout-cfg "stack:Shots" 'list)
(check-equal "set-view switches a stack's view mode"
             'list
             (let ((item (car (reverse (get-dock-items %layout-cfg)))))
               (dock-item-view-mode item)))

;; The override file is real Scheme data, so it can be read back with `read`.
(define %saved-layout
  (call-with-input-file (dock-layout-path %layout-cfg) read))
(check "the override file contains an alist"
       (and (list? %saved-layout) (every pair? %saved-layout)))
(check-equal "the saved order is stored"
             '("app:C" "app:A")
             (assq-ref %saved-layout 'order))
(check-equal "the saved removals are stored"
             '("app:B")
             (assq-ref %saved-layout 'removed))
(check-equal "the saved additions are stored"
             '(("app" "D" "d-icon" "d --start" "")
               ("stack" "Shots" "folder" "/tmp/shots" "list"))
             (assq-ref %saved-layout 'added))
(check-equal "the saved stack view mode is stored"
             'list
             (assoc-ref (assq-ref %saved-layout 'views) "stack:Shots"))

;; A hand written override file is applied on load: this is what makes the
;; layout survive a restart.
(define %preset-cfg (tmp-path "layout/preset-settings.scm"))
(write-file (dock-layout-path %preset-cfg)
            "((order \"app:Z\" \"app:A\")
  (removed \"app:Skip\")
  (added (\"app\" \"New\" \"new-icon\" \"new\" \"\"))
  (views))
")
(configure-dock! #:config-path %preset-cfg
                 #:items (list (app-item #:name "A" #:icon "a" #:exec "a")
                               (app-item #:name "Skip" #:icon "s" #:exec "s")
                               (app-item #:name "Z" #:icon "z" #:exec "z")))
(check-equal "a stored layout is replayed on top of the settings file"
             '("app:Z" "app:A" "app:New")
             (map dock-item-key (get-dock-items %preset-cfg)))

;; The dock's ready-made widgets can be added to the layout too, by name -- that
;; is what the Preferences window's "Add an item" row writes.
(define %widget-cfg (tmp-path "layout/widget-settings.scm"))
(configure-dock! #:config-path %widget-cfg
                 #:items (list (app-item #:name "A" #:icon "a" #:exec "a")))
(dock-layout-add! %widget-cfg "preset" "trash" "" "" "")
(dock-layout-add! %widget-cfg "preset" "clock" "" "" "")
(dock-layout-add! %widget-cfg "preset" "ram" "" "" "")
(check-equal "preset descriptors are replayed as the dock's widgets"
             '("app:A" "trash:Trash" "dynamic:Clock" "dynamic:RAM Usage")
             (map dock-item-key (get-dock-items %widget-cfg)))
(check-equal "the replayed RAM widget is a live gauge"
             #t
             (let ((item (car (reverse (get-dock-items %widget-cfg)))))
               (and (dock-item-meter? item) (procedure? (dock-item-poll-fn item)))))

;; Adding the same widget twice keeps one of it.
(dock-layout-add! %widget-cfg "preset" "ram" "" "" "")
(check-equal "adding the same preset twice is idempotent"
             4 (length (get-dock-items %widget-cfg)))

;; ...and it can be taken back out with the key it appeared under, which is what
;; "Remove from Dock" hands over.
(dock-layout-remove! %widget-cfg "dynamic:RAM Usage")
(check-equal "a preset widget can be removed by its item key"
             '("app:A" "trash:Trash" "dynamic:Clock")
             (map dock-item-key (get-dock-items %widget-cfg)))
(check-equal "removing a preset widget also drops its stored descriptor"
             '()
             (filter (lambda (desc) (equal? desc '("preset" "ram" "" "" "")))
                     (assq-ref (dock-layout-ref %widget-cfg) 'added)))

;; An unknown preset in the file is a warning, not a broken dock.
(define %unknown-widget-cfg (tmp-path "layout/unknown-widget.scm"))
(write-file (dock-layout-path %unknown-widget-cfg)
            "((order) (removed) (added (\"preset\" \"no-such-widget\" \"\" \"\" \"\")) (views))
")
(configure-dock! #:config-path %unknown-widget-cfg
                 #:items (list (app-item #:name "Solo" #:icon "s" #:exec "s")))
(check-equal "an unknown stored preset is skipped"
             '("app:Solo")
             (map dock-item-key (get-dock-items %unknown-widget-cfg)))

;; A broken override file must never take the dock down.
(define %broken-cfg (tmp-path "layout/broken-settings.scm"))
(write-file (dock-layout-path %broken-cfg) "(this is not (a layout")
(configure-dock! #:config-path %broken-cfg
                 #:items (list (app-item #:name "Only" #:icon "o" #:exec "o")))
(check-equal "a malformed override file is ignored"
             '("app:Only")
             (map dock-item-key (get-dock-items %broken-cfg)))

;; Resetting forgets everything again.
(dock-layout-reset! %layout-cfg)
(check-equal "reset restores the configured layout"
             '("app:A" "app:B" "separator:" "app:C")
             (map dock-item-key (get-dock-items %layout-cfg)))

;; The override file is re-read every time it is needed, so a layout written by
;; another dock instance (or by hand) is visible on the next load instead of
;; being masked by a copy parsed at startup.
(define %reread-cfg (tmp-path "layout/reread-settings.scm"))
(configure-dock! #:config-path %reread-cfg
                 #:items (list (app-item #:name "A" #:icon "a" #:exec "a")
                               (app-item #:name "B" #:icon "b" #:exec "b")
                               (app-item #:name "C" #:icon "c" #:exec "c")))
(dock-layout-set-order! %reread-cfg '("app:C" "app:B" "app:A"))
(check-equal "the first read applies the stored order"
             '("app:C" "app:B" "app:A")
             (map dock-item-key (get-dock-items %reread-cfg)))

;; A second writer replaces the file while the dock is running.
(write-file (dock-layout-path %reread-cfg)
            "((order \"app:B\" \"app:C\" \"app:A\") (removed) (added) (views))\n")
(check-equal "a layout changed on disk is picked up without a restart"
             '("app:B" "app:C" "app:A")
             (map dock-item-key (get-dock-items %reread-cfg)))

;; A dock with no settings path of its own -- the fallback dock, or a REPL call
;; with no arguments -- uses the layout written for the default settings file
;; instead of dropping its overrides because the key is not a string.
(define %fallback-root (tmp-path "fallback"))
(define %fallback-cfg (string-append %fallback-root "/lambdock/settings.scm"))

(with-env `(("XDG_CONFIG_HOME" . ,%fallback-root))
  (lambda ()
    (configure-dock! #:config-path %fallback-cfg
                     #:items (list (app-item #:name "A" #:icon "a" #:exec "a")
                                   (app-item #:name "B" #:icon "b" #:exec "b")))
    (dock-layout-set-order! %fallback-cfg '("app:B" "app:A"))
    (check-equal "a PATH-less dock applies the default settings layout"
                 '("app:B" "app:A")
                 (map dock-item-key (get-dock-items)))
    (dock-layout-reset! %fallback-cfg)))

;; =============================================================================
;; Meter items, the numeric poll helpers and the shelf flare
;; =============================================================================

(define %plain-dynamic (dynamic-item #:name "Plain"))
(check-equal "dynamic items are text by default"
             #f (dock-item-meter? %plain-dynamic))
(check-equal "dynamic items have no unit by default"
             "" (dock-item-unit %plain-dynamic))
(check-equal "dynamic items fill at 100 by default"
             100 (dock-item-max %plain-dynamic))

(define %gauge (dynamic-item #:name "Gauge"
                             #:poll-fn (lambda () 42)
                             #:meter? #t
                             #:unit "%"
                             #:max 50))
(check-equal "dynamic-item can be a meter"
             #t (dock-item-meter? %gauge))
(check-equal "a meter keeps its unit" "%" (dock-item-unit %gauge))
(check-equal "a meter keeps its maximum" 50 (dock-item-max %gauge))
(check-equal "a meter's poll function is the one it was given"
             42 ((dock-item-poll-fn %gauge)))

;; The presets are meters by default and read numbers, which is what the gauge
;; needs; #:meter? #f falls back to the old text items.
(define %ram (ram-item))
(check-equal "ram-item is a meter by default" #t (dock-item-meter? %ram))
(check-equal "ram-item uses percent" "%" (dock-item-unit %ram))
(check-equal "ram-item fills at 100%" 100 (dock-item-max %ram))
(check "ram-item's poller returns a number (or nothing)"
       (let ((value ((dock-item-poll-fn %ram))))
         (or (number? value) (not value))))

(define %ram-text (ram-item #:meter? #f))
(check-equal "ram-item can still be text"
             #f (dock-item-meter? %ram-text))
(check-matches "ram-item's text poller returns a RAM reading"
               "^RAM " ((dock-item-poll-fn %ram-text)))

(define %cpu (cpu-item))
(check-equal "cpu-item is a meter by default" #t (dock-item-meter? %cpu))

(define %temp (cpu-temp-item))
(check-equal "cpu-temp-item is a meter by default" #t (dock-item-meter? %temp))
(check-equal "cpu-temp-item shows degrees" "°C" (dock-item-unit %temp))

;; Mixing the two forms is allowed: the meter knobs are independent of the poll
;; function's return type.
(check-equal "the clock stays a text item"
             #f (dock-item-meter? (clock-item)))

;; --- the shelf flare --------------------------------------------------------

(define %flare-cfg (tmp-path "flare.scm"))
(write-file %flare-cfg
            "(define dock-shelf-flare 26)
(define dock-shelf-margin -23)
")
(load-dock-config! %flare-cfg)
(check-equal "the keystone lean is read from the config"
             26 (get-dock-shelf-flare %flare-cfg))
(check-equal "the flare is independent of the margin"
             -23 (get-dock-shelf-margin %flare-cfg))
(check-equal "an unset flare means a rectangular slab"
             0 (get-dock-shelf-flare (tmp-path "no-flare.scm")))

(set-dock-shelf-flare! 40 %flare-cfg)
(check-equal "set-dock-shelf-flare! updates the targeted config"
             40 (get-dock-shelf-flare %flare-cfg))

;; --- the capsule's end padding ---------------------------------------------

(check-equal "the capsule padding defaults to 12"
             12 (get-dock-capsule-padding (tmp-path "no-padding.scm")))

(define %padding-cfg (tmp-path "padding.scm"))
(write-file %padding-cfg
            "(define dock-capsule-padding 8)
")
(load-dock-config! %padding-cfg)
(check-equal "the capsule padding is read from the config"
             8 (get-dock-capsule-padding %padding-cfg))

(set-dock-capsule-padding! 0 %padding-cfg)
(check-equal "set-dock-capsule-padding! accepts zero"
             0 (get-dock-capsule-padding %padding-cfg))
(set-dock-capsule-padding! 20 %padding-cfg)
(check-equal "set-dock-capsule-padding! updates the targeted config"
             20 (get-dock-capsule-padding %padding-cfg))

;; It is a layout knob, not a shelf knob: it works without any shelf geometry.
(check-equal "the padding is independent of the shelf"
             0 (get-dock-shelf-flare %padding-cfg))

;; --- the launchpad -----------------------------------------------------------

(check-equal "launchpad icon size defaults to 80"
             80 (get-dock-launchpad-icon-size (tmp-path "no-launchpad.scm")))
(check-equal "launchpad columns default to automatic"
             0 (get-dock-launchpad-columns (tmp-path "no-launchpad.scm")))
(check-equal "the launchpad is solid unless asked otherwise"
             #f (get-dock-launchpad-blur? (tmp-path "no-launchpad.scm")))

(define %launchpad-cfg (tmp-path "launchpad.scm"))
(write-file %launchpad-cfg
            "(define dock-launchpad-icon-size 80)
(define dock-launchpad-columns 5)
(define dock-launchpad-blur? #t)
")
(load-dock-config! %launchpad-cfg)
(check-equal "the launchpad icon size is read from the config"
             80 (get-dock-launchpad-icon-size %launchpad-cfg))
(check-equal "the launchpad column count is read from the config"
             5 (get-dock-launchpad-columns %launchpad-cfg))
(check-equal "the frosted background is read from the config"
             #t (get-dock-launchpad-blur? %launchpad-cfg))

;; The launchpad's close button sits on the left unless asked otherwise, and
;; only "right" is a side: anything else is the documented default.
(check-equal "the launchpad close button is on the left by default"
             'left (get-dock-launchpad-close-side %launchpad-cfg))

(define %launchpad-side-cfg (tmp-path "launchpad-side.scm"))
(write-file %launchpad-side-cfg "(define dock-launchpad-close-side 'right)\n")
(load-dock-config! %launchpad-side-cfg)
(check-equal "the close side is read from the config"
             'right (get-dock-launchpad-close-side %launchpad-side-cfg))

(set-dock-launchpad-close-side! 'left %launchpad-side-cfg)
(check-equal "set-dock-launchpad-close-side! moves it back"
             'left (get-dock-launchpad-close-side %launchpad-side-cfg))
(set-dock-launchpad-close-side! 'sideways %launchpad-side-cfg)
(check-equal "an unknown side falls back to the left"
             'left (get-dock-launchpad-close-side %launchpad-side-cfg))

;; --- accessibility -----------------------------------------------------------

(check-equal "motion is not reduced by default"
             #f (get-dock-reduce-motion? (tmp-path "no-motion.scm")))

(define %motion-cfg (tmp-path "motion.scm"))
(write-file %motion-cfg "(define dock-reduce-motion? #t)\n")
(load-dock-config! %motion-cfg)
(check-equal "the reduced-motion flag is read from the config"
             #t (get-dock-reduce-motion? %motion-cfg))

;; =============================================================================
;; (lambdock prefs) — GUI preference overrides
;; =============================================================================

(define %prefs-cfg (tmp-path "prefs.scm"))
(write-file %prefs-cfg
            "(define dock-icon-size 48)
(define dock-auto-hide? #f)
(define dock-theme 'vanilla)
")
(load-dock-config! %prefs-cfg)
(check-equal "a fresh config starts from the settings file"
             48 (get-dock-icon-size %prefs-cfg))
(check-equal "a fresh config has no GUI overrides"
             '() (dock-preferences-read %prefs-cfg))
(check-matches "the override file is named after the settings file"
               "preferences-prefs\\.scm$" (dock-preferences-path %prefs-cfg))

;; A GUI edit updates the running dock immediately...
(set-dock-preference! 'dock-icon-size 64 %prefs-cfg)
(check-equal "set-dock-preference! applies the edit live"
             64 (get-dock-icon-size %prefs-cfg))
(check "set-dock-preference! writes the override file"
       (file-exists? (dock-preferences-path %prefs-cfg)))
(check-equal "the stored override is an alist of settings"
             '((dock-icon-size . 64)) (dock-preferences-read %prefs-cfg))

;; ...and survives reloading the generated settings file.
(load-dock-config! %prefs-cfg)
(check-equal "a GUI edit wins over the settings file on reload"
             64 (get-dock-icon-size %prefs-cfg))

(set-dock-preference! 'dock-auto-hide? #t %prefs-cfg)
(set-dock-preference! 'dock-theme 'platinum %prefs-cfg)
(check-equal "booleans are remembered" #t (get-dock-auto-hide? %prefs-cfg))
(check-equal "symbols are remembered" 'platinum
             (get-dock-theme %prefs-cfg))

(set-dock-preference! 'dock-launchpad-icon-size 112 %prefs-cfg)
(set-dock-preference! 'dock-launchpad-columns 4 %prefs-cfg)
(set-dock-preference! 'dock-launchpad-blur? #t %prefs-cfg)
(check-equal "launchpad numbers are remembered"
             112 (get-dock-launchpad-icon-size %prefs-cfg))
(check-equal "launchpad columns are remembered"
             4 (get-dock-launchpad-columns %prefs-cfg))
(check-equal "the launchpad blur preference is remembered"
             #t (get-dock-launchpad-blur? %prefs-cfg))

(set-dock-preference! 'dock-reduce-motion? #t %prefs-cfg)
(check-equal "the reduced-motion preference is remembered"
             #t (get-dock-reduce-motion? %prefs-cfg))

;; Editing the same key twice replaces its entry instead of piling up.
(set-dock-preference! 'dock-icon-size 56 %prefs-cfg)
(check-equal "one entry per edited key"
             1 (length (filter (lambda (pair)
                                 (eq? (car pair) 'dock-icon-size))
                               (dock-preferences-read %prefs-cfg))))
(check-equal "the newest value wins" 56 (get-dock-icon-size %prefs-cfg))

;; apply-dock-preferences is what the loader consumes: the overrides are
;; prepended to the settings alist, so `assq' finds them first.
(define %apply-cfg (tmp-path "apply.scm"))
(write-file %apply-cfg "(define dock-icon-size 48)\n")
(load-dock-config! %apply-cfg)
(reset-dock-preferences! %apply-cfg)
(save-dock-preference! %apply-cfg 'dock-icon-size 72)
(check-equal "apply-dock-preferences prepends the overrides"
             '((dock-icon-size . 72) (icon-size . 48))
             (apply-dock-preferences '((icon-size . 48)) %apply-cfg))

;; reset forgets everything and the settings file takes over again.
(reset-dock-preferences! %prefs-cfg)
(check-not "reset removes the override file"
           (file-exists? (dock-preferences-path %prefs-cfg)))
(load-dock-config! %prefs-cfg)
(check-equal "reset restores the settings file value"
             48 (get-dock-icon-size %prefs-cfg))
(check-equal "reset restores the settings file theme"
             'vanilla (get-dock-theme %prefs-cfg))

;; The hover animation is one setting with two keys, and a GUI edit has to beat
;; both halves of the settings file, not just the one the dropdown names.
(define %hover-prefs-cfg (tmp-path "hover-prefs.scm"))
(write-file %hover-prefs-cfg "(define dock-hover-animate? #f)\n")
(load-dock-config! %hover-prefs-cfg)
(check-equal "a settings file can turn the magnification off"
             'none (get-dock-hover-style %hover-prefs-cfg))
(set-dock-preference! 'dock-hover-style 'swell %hover-prefs-cfg)
(check-equal "picking a style in Preferences magnifies again"
             'swell (get-dock-hover-style %hover-prefs-cfg))
(load-dock-config! %hover-prefs-cfg)
(check-equal "the style edit survives the reload that used to undo it"
             'swell (get-dock-hover-style %hover-prefs-cfg))
(set-dock-preference! 'dock-hover-style 'none %hover-prefs-cfg)
(load-dock-config! %hover-prefs-cfg)
(check-equal "picking None from the dropdown is remembered too"
             'none (get-dock-hover-style %hover-prefs-cfg))

;; =============================================================================
;; (lambdock looks) — whole-dock recipes
;; =============================================================================

(check "preset-look resolves a shipped look"
       (pair? (preset-look 'brushed)))
(check-equal "look-settings is the same accessor"
             (preset-look 'brushed) (look-settings 'brushed))
(check "look? knows a shipped look" (look? 'platinum-dark))
(check-not "look? rejects a made-up look" (look? 'brushed-dock-of-theseus))
(check-not "preset-look returns #f for an unknown look"
           (preset-look 'no-such-look))
(check-not "preset-look returns #f for a non-symbol"
           (preset-look 42))

(check-equal "look-name resolves the taskbar alias"
             'plain-taskbar (look-name 'taskbar))
(check-equal "look-name resolves a theme name to its look"
             'frost (look-name 'frost))
(check-equal "look-name accepts a string"
             'glass-dark (look-name "glass-dark"))
(check-not "look-name returns #f for an unknown name"
           (look-name 'nonsense))

(check-equal "look-setting reads a recipe value"
             52 (look-setting 'glass 'icon-size))
(check-equal "look-setting accepts the prefixed spelling"
             52 (look-setting 'glass 'dock-icon-size))
(check-equal "look-setting reads the theme"
             'platinum (look-setting 'platinum 'theme))
(check-not "look-setting returns #f for a missing key"
           (look-setting 'platinum 'no-such-setting))

(check-equal "the tiger recipe wears the tiger theme"
             'brushed (look-setting 'brushed 'theme))
(check-equal "the tiger strip is glass above the icons"
             14 (look-setting 'brushed 'shelf-margin))
(check-equal "the tiger strip has a front lip"
             6 (look-setting 'brushed 'shelf-front))

;; Every recipe has to be a complete dock description: switching looks live
;; must never inherit a number from the look that was there before.
(define %look-required-keys
  '(theme icon-size item-spacing capsule-padding mode show-window-titles?
    hover-animate?
    shelf-tilt shelf-perspective shelf-margin shelf-front shelf-flare
    reflection reflection-intensity reflection-blur))

(define (look-integer-in? value lo hi)
  (and (integer? value) (>= value lo) (<= value hi)))

(define (look-real-in? value lo hi)
  (and (real? value) (>= value lo) (<= value hi)))

(define (look-problem look-entry)
  "Why LOOK-ENTRY is not a usable recipe, or #f when it is."
  (let* ((name (car look-entry))
         (settings (cdr look-entry))
         (ref (lambda (key) (assq-ref settings key))))
    (cond
     ((not (symbol? name)) "name is not a symbol")
     ((any (lambda (key) (not (assq key settings))) %look-required-keys)
      "missing a required setting")
     ((not (symbol? (ref 'theme))) "theme is not a symbol")
     ((not (look-integer-in? (ref 'icon-size) 8 256)) "icon-size out of range")
     ((not (look-integer-in? (ref 'item-spacing) 0 64)) "item-spacing out of range")
     ((not (look-integer-in? (ref 'capsule-padding) 0 96))
      "capsule-padding out of range")
     ((not (memq (ref 'mode) '(dock taskbar))) "mode is not dock or taskbar")
     ((not (boolean? (ref 'show-window-titles?)))
      "show-window-titles? is not a boolean")
     ((not (boolean? (ref 'hover-animate?)))
      "hover-animate? is not a boolean")
     ((not (look-real-in? (ref 'shelf-tilt) -45 45)) "shelf-tilt out of range")
     ((not (look-integer-in? (ref 'shelf-perspective) 50 5000))
      "shelf-perspective out of range")
     ((not (look-integer-in? (ref 'shelf-margin) -200 200))
      "shelf-margin out of range")
     ((not (look-integer-in? (ref 'shelf-front) 0 200))
      "shelf-front out of range")
     ((not (look-integer-in? (ref 'shelf-flare) -80 80))
      "shelf-flare out of range")
     ((not (look-real-in? (ref 'reflection) 0 2)) "reflection out of range")
     ((not (look-real-in? (ref 'reflection-intensity) 0 1))
      "reflection-intensity out of range")
     ((not (look-real-in? (ref 'reflection-blur) 0 0.25))
      "reflection-blur out of range")
     (else #f))))

(define %look-problems
  (filter-map (lambda (entry)
                (let ((problem (look-problem entry)))
                  (and problem (cons (car entry) problem))))
              dock-looks))

(check-equal "every look recipe is complete and in range"
             '() %look-problems)

(check-equal "every look alias points at a real recipe"
             '()
             (filter (lambda (alias) (not (assq (cdr alias) dock-looks)))
                     look-aliases))

;; Every shipped theme should have a look that was designed for it, so a user
;; can name a theme and get the dock it belongs to.
(define %shipped-themes
  '(vanilla vanilla-light frost frost-dark solarized-light
    ambiance nature brushed dune stage glass
    glass-dark platinum platinum-dark luna
    aurora seven tiles island))

(check-equal "every shipped theme has a look that wears it"
             '()
             (filter (lambda (theme)
                       (not (any (lambda (entry)
                                   (eq? theme (assq-ref (cdr entry) 'theme)))
                                 dock-looks)))
                     %shipped-themes))

;; The five taskbar looks are one family: they must all be bars (taskbar mode,
;; 32px icons, no shelf geometry) and only differ in their chrome -- the labels
;; are on where that era showed them (Luna, Aurora) and off where it did not
;; (Seven, Tiles, Island).
(define %taskbar-looks
  '((luna . #t)
    (aurora . #t)
    (seven . #f)
    (tiles . #f)
    (island . #f)))

(check-equal "every taskbar look is a bar of 32px icons with no shelf"
             '()
             (filter-map
              (lambda (entry)
                (let* ((name (car entry))
                       (look (preset-look name))
                       (theme (assq-ref look 'theme)))
                  (and (or (not (eq? (assq-ref look 'mode) 'taskbar))
                           (not (equal? (assq-ref look 'icon-size) 32))
                           (not (equal? (assq-ref look 'shelf-margin) 24))
                           (not (equal? (assq-ref look 'shelf-front) 0))
                           (not (equal? (assq-ref look 'shelf-flare) 0))
                           (not (equal? (assq-ref look 'shelf-tilt) 0))
                           (not (equal? (assq-ref look 'reflection) 0.0))
                           (not (memq theme '(luna aurora seven tiles island))))
                       (cons name theme))))
              %taskbar-looks))

(check-equal "window titles follow what each taskbar era showed"
             '()
             (filter-map (lambda (entry)
                           (let ((shown (assq-ref (preset-look (car entry))
                                                  'show-window-titles?)))
                             (and (not (eq? shown (cdr entry))) (car entry))))
                         %taskbar-looks))

(check-equal "the taskbar looks get airier from Luna to Island"
             '(0 4 6 4 8)
             (map (lambda (name) (look-setting name 'item-spacing))
                  (map car %taskbar-looks)))

(check-equal "the luna look wears the luna theme"
             'luna (look-setting 'luna 'theme))
(check-equal "the seven look wears the seven theme"
             'seven (look-setting 'seven 'theme))
(check-equal "the island look wears the island theme"
             'island (look-setting 'island 'theme))

;; --- the loader resolves a look ---------------------------------------------

(define %look-cfg (tmp-path "look-settings.scm"))
(write-file %look-cfg
            "(define dock-look 'platinum)
(define dock-items (list (app-item #:name \"Look\"
                                   #:icon \"look\"
                                   #:exec \"look\")))
")
(load-dock-config! %look-cfg)
(check-equal "dock-look brings the recipe's theme"
             'platinum (get-dock-theme %look-cfg))
(check-equal "dock-look brings the recipe's icon size"
             48 (get-dock-icon-size %look-cfg))
(check-equal "dock-look brings the recipe's spacing"
             4 (get-dock-item-spacing %look-cfg))
(check-equal "dock-look brings the recipe's end padding"
             8 (get-dock-capsule-padding %look-cfg))
(check-equal "dock-look brings the recipe's overhang"
             -18 (get-dock-shelf-margin %look-cfg))
(check-equal "dock-look brings the recipe's front glass"
             24 (get-dock-shelf-front %look-cfg))
(check-equal "dock-look brings the recipe's keystone"
             24 (get-dock-shelf-flare %look-cfg))
(check-equal "dock-look brings the recipe's reflection band"
             0.30 (get-dock-reflection %look-cfg))

;; The dark sibling: only the theme moves.
(define %look-dark-cfg (tmp-path "look-dark.scm"))
(write-file %look-dark-cfg "(define dock-look 'platinum-dark)\n")
(load-dock-config! %look-dark-cfg)
(check-equal "the dark sibling brings the dark theme"
             'platinum-dark (get-dock-theme %look-dark-cfg))
(check-equal "the dark sibling keeps the geometry"
             -18 (get-dock-shelf-margin %look-dark-cfg))

;; A string works too, and a taskbar look switches the mode.
(define %look-taskbar-cfg (tmp-path "look-taskbar.scm"))
(write-file %look-taskbar-cfg "(define dock-look \"luna\")\n")
(load-dock-config! %look-taskbar-cfg)
(check-equal "a look given as a string is resolved"
             'luna (get-dock-theme %look-taskbar-cfg))
(check-equal "the luna look is a taskbar"
             'taskbar (get-dock-mode %look-taskbar-cfg))
(check-equal "the luna look shows window titles"
             #t (get-dock-show-window-titles? %look-taskbar-cfg))

;; The next era along: the same kind of bar, with labels off.
(define %look-win7-cfg (tmp-path "look-win7.scm"))
(write-file %look-win7-cfg "(define dock-look 'seven)\n")
(load-dock-config! %look-win7-cfg)
(check-equal "the seven look brings the seven theme"
             'seven (get-dock-theme %look-win7-cfg))
(check-equal "the seven look is a taskbar"
             'taskbar (get-dock-mode %look-win7-cfg))
(check-equal "the seven look hides window titles"
             #f (get-dock-show-window-titles? %look-win7-cfg))
(check-equal "the seven look spaces its icons"
             6 (get-dock-item-spacing %look-win7-cfg))
(check-equal "the seven look pads the bar's ends"
             8 (get-dock-capsule-padding %look-win7-cfg))

;; A look carries the dock's manners too: the shelf look docks magnified the icons
;; under the pointer, no taskbar ever did.
(check-equal "the shelf looks magnify"
             #t (look-setting 'platinum 'hover-animate?))
(check-equal "the taskbar looks do not magnify"
             '()
             (filter (lambda (entry)
                       (assq-ref (preset-look (car entry)) 'hover-animate?))
                     %taskbar-looks))
(check-not "the plain taskbar does not magnify either"
           (look-setting 'plain-taskbar 'hover-animate?))

;; ...and apply-look! sets and clears it, so switching families switches manners
;; without forgetting the curve the dock is drawn with.
(define %look-magnify-cfg (tmp-path "look-magnify.scm"))
(write-file %look-magnify-cfg "(define dock-hover-animate? #t)
(define dock-hover-style 'swell)
")
(load-dock-config! %look-magnify-cfg)
(apply-look! 'island %look-magnify-cfg)
(check-equal "a taskbar look turns the magnification off"
             #f (get-dock-hover-animate? %look-magnify-cfg))
(check-equal "and the dock reports no animation"
             'none (get-dock-hover-style %look-magnify-cfg))
(apply-look! 'glass %look-magnify-cfg)
(check-equal "a shelf look turns the magnification back on"
             #t (get-dock-hover-animate? %look-magnify-cfg))
(check-equal "with the curve the settings file named"
             'swell (get-dock-hover-style %look-magnify-cfg))

;; What the file says itself beats the recipe.
(define %look-override-cfg (tmp-path "look-override.scm"))
(write-file %look-override-cfg
            "(define dock-look 'glass)
(define dock-icon-size 40)
(define dock-theme 'vanilla)
(define dock-shelf-margin 30)
")
(load-dock-config! %look-override-cfg)
(check-equal "an explicit icon size wins over the recipe"
             40 (get-dock-icon-size %look-override-cfg))
(check-equal "an explicit theme wins over the recipe"
             'vanilla (get-dock-theme %look-override-cfg))
(check-equal "an explicit shelf number wins over the recipe"
             30 (get-dock-shelf-margin %look-override-cfg))
(check-equal "the rest of the recipe still applies"
             16 (get-dock-capsule-padding %look-override-cfg))

;; An unknown look is a warning, not a crash: the file's own settings load and
;; the dock stays flat.
(define %look-bogus-cfg (tmp-path "look-bogus.scm"))
(write-file %look-bogus-cfg
            "(define dock-look 'no-such-look)
(define dock-icon-size 36)
")
(load-dock-config! %look-bogus-cfg)
(check-equal "an unknown look keeps the file's own settings"
             36 (get-dock-icon-size %look-bogus-cfg))
(check-equal "an unknown look leaves the theme alone"
             'vanilla (get-dock-theme %look-bogus-cfg))
(check-equal "an unknown look leaves the shelf flat"
             24 (get-dock-shelf-margin %look-bogus-cfg))

;; --- apply-look! restyles a running dock ------------------------------------

(define %apply-look-cfg (tmp-path "look-apply.scm"))
(write-file %apply-look-cfg "(define dock-icon-size 48)\n")
(load-dock-config! %apply-look-cfg)

(check "apply-look! reports success"
       (apply-look! 'glass-dark %apply-look-cfg))
(check-equal "apply-look! switches the theme"
             'glass-dark (get-dock-theme %apply-look-cfg))
(check-equal "apply-look! switches the icon size"
             52 (get-dock-icon-size %apply-look-cfg))
(check-equal "apply-look! switches the end padding"
             16 (get-dock-capsule-padding %apply-look-cfg))

;; A shelf look writes the whole geometry...
(apply-look! 'frost %apply-look-cfg)
(check-equal "apply-look! sets the overhang"
             -20 (get-dock-shelf-margin %apply-look-cfg))
(check-equal "apply-look! sets the front glass"
             28 (get-dock-shelf-front %apply-look-cfg))
(check-equal "apply-look! sets the keystone"
             26 (get-dock-shelf-flare %apply-look-cfg))
(check-equal "apply-look! sets the reflection band"
             0.42 (get-dock-reflection %apply-look-cfg))

;; ...and a flat look takes it all back again, instead of inheriting it.
(apply-look! 'glass %apply-look-cfg)
(check-equal "a flat look resets the overhang"
             24 (get-dock-shelf-margin %apply-look-cfg))
(check-equal "a flat look resets the front glass"
             0 (get-dock-shelf-front %apply-look-cfg))
(check-equal "a flat look resets the keystone"
             0 (get-dock-shelf-flare %apply-look-cfg))
(check-equal "a flat look resets the reflection band"
             0.0 (get-dock-reflection %apply-look-cfg))
(check-equal "a flat look returns to dock mode"
             'dock (get-dock-mode %apply-look-cfg))

;; An unknown look changes nothing and says so.
(define %theme-before-apply (get-dock-theme %apply-look-cfg))
(check-not "apply-look! refuses an unknown look"
           (apply-look! 'no-such-look %apply-look-cfg))
(check-equal "a refused look leaves the dock untouched"
             %theme-before-apply (get-dock-theme %apply-look-cfg))

;; apply-look! also takes a config key, like the setters do.
(configure-dock! #:config-path 'look-repl-dock #:theme 'vanilla)
(apply-look! 'ambiance 'look-repl-dock)
(check-equal "apply-look! targets one dock when given its key"
             'ambiance (get-dock-theme 'look-repl-dock))

;; =============================================================================
;; Mirror docks: the same item list, read twice
;; =============================================================================

(define %mirror-source (tmp-path "mirror/settings-games.scm"))
(define %mirror-dock (tmp-path "mirror/settings-shelf.scm"))

(configure-dock! #:config-path %mirror-source
                 #:items (list (app-item #:name "Steam" #:icon "steam"
                                         #:exec "steam")
                               (stack-item #:name "Downloads" #:path "/tmp")
                               (trash-item)))
(configure-dock! #:config-path %mirror-dock
                 #:mirror-of "settings-games.scm")

(check-equal "a mirror shows the source dock's items"
             '("app:Steam" "stack:Downloads" "trash:Trash")
             (map dock-item-key (get-dock-items %mirror-dock)))
(check-equal "a mirror records the source it was configured with"
             "settings-games.scm" (get-dock-mirror-of %mirror-dock))

;; A mirror is a filter, not a copy: it can keep only some kinds.
(configure-dock! #:config-path %mirror-dock
                 #:mirror-of %mirror-source
                 #:mirror-kinds '(stack trash))
(check-equal "mirror-kinds keeps only the requested kinds"
             '("stack:Downloads" "trash:Trash")
             (map dock-item-key (get-dock-items %mirror-dock)))

;; ...and drop individual items by the key the rest of the dock uses.
(configure-dock! #:config-path %mirror-dock
                 #:mirror-of %mirror-source
                 #:mirror-exclude '("trash:Trash"))
(check-equal "mirror-exclude drops one item key"
             '("app:Steam" "stack:Downloads")
             (map dock-item-key (get-dock-items %mirror-dock)))

;; The source's own drag-and-drop order is what the mirror reads: it is the same
;; value, so there is nothing to keep in sync.
(configure-dock! #:config-path %mirror-dock #:mirror-of %mirror-source)
(dock-layout-set-order! %mirror-source '("trash:Trash" "app:Steam"))
(check-equal "a mirror sees the source's layout order"
             '("trash:Trash" "app:Steam" "stack:Downloads")
             (map dock-item-key (get-dock-items %mirror-dock)))
(dock-layout-reset! %mirror-source)

;; A source that is not loaded (a typo, or a dock not created yet) is an empty
;; shelf, not a crash or a recursive read.
(configure-dock! #:config-path %mirror-dock
                 #:mirror-of "settings-no-such-dock.scm")
(check-equal "an unknown mirror source shows no items"
             '() (get-dock-items %mirror-dock))

(configure-dock! #:config-path %mirror-dock #:mirror-of %mirror-dock)
(check-equal "a mirror that names itself shows no items"
             '() (get-dock-items %mirror-dock))

;; Restore a well-formed mirror for the export test below.
(configure-dock! #:config-path %mirror-dock
                 #:mirror-of "settings-games.scm")

;; =============================================================================
;; Capturing the resolved dock as settings.scm
;; =============================================================================

(define %export-cfg (tmp-path "export/settings.scm"))
(configure-dock! #:config-path %export-cfg
                 #:position 'right
                 #:theme 'frost
                 #:icon-size 64
                 #:item-spacing 6
                 #:auto-hide? #t
                 #:autohide-delay 275
                 #:items (list (app-item #:name "Terminal"
                                         #:icon "Alacritty"
                                         #:exec "alacritty")
                               (ram-item)
                               (stack-item #:name "Downloads"
                                           #:path "/tmp/dl"
                                           #:view-mode 'list)))

(define %export-text (dock-settings-scm %export-cfg))
(check-string "the export is non-empty text" %export-text)
(check-matches "the export writes the position"
               "\\(define dock-position 'right\\)" %export-text)
(check-matches "the export writes the theme"
               "\\(define dock-theme 'frost\\)" %export-text)
(check-matches "the export writes the sizes"
               "\\(define dock-icon-size 64\\)" %export-text)
(check-matches "the export writes the hover animation"
               "\\(define dock-hover-style 'fisheye\\)" %export-text)
(check-matches "the export writes an app launcher"
               "\\(app-item #:name \"Terminal\" #:icon \"Alacritty\" #:exec \"alacritty\"\\)"
               %export-text)
(check-matches "the export rebuilds a preset by name"
               "\\(ram-item" %export-text)
(check-matches "the export writes a stack's folder and view"
               "#:path \"/tmp/dl\" #:view-mode 'list" %export-text)

;; The real proof: the loader reads the exported text back into the same dock.
(define %export-file (tmp-path "export/reload.scm"))
(ensure-directory (dirname %export-file))
(write-file %export-file %export-text)
(load-dock-config! %export-file)
(check-equal "the exported text loads back to the same item keys"
             (map dock-item-key (get-dock-items %export-cfg))
             (map dock-item-key (get-dock-items %export-file)))
(check-equal "the exported text loads back to the same theme"
             'frost (get-dock-theme %export-file))
(check-equal "the exported text loads back to the same icon size"
             64 (get-dock-icon-size %export-file))
(check-equal "the exported text loads back to the same edge"
             'right (get-dock-position %export-file))
(check-equal "the exported text loads back to the same auto-hide"
             #t (get-dock-auto-hide? %export-file))
(check-equal "the exported text loads back to the same auto-hide delay"
             275 (get-dock-autohide-delay %export-file))
(check-equal "the exported text loads back to the same hover animation"
             'fisheye (get-dock-hover-style %export-file))

;; A style picked at runtime is what the export writes back, and the file it
;; writes loads back as the same dock.
(set-dock-hover-style! 'swell %export-cfg)
(check-matches "the export writes the hover animation the dock is drawing"
               "\\(define dock-hover-style 'swell\\)"
               (dock-settings-scm %export-cfg))
(define %hover-export-file (tmp-path "export/hover.scm"))
(write-file %hover-export-file (dock-settings-scm %export-cfg))
(load-dock-config! %hover-export-file)
(check-equal "the exported swell loads back as a swell"
             'swell (get-dock-hover-style %hover-export-file))
(check-equal "and the exported dock magnifies"
             #t (get-dock-hover-animate? %hover-export-file))

;; Writing it out: an explicit target, then the state directory by default.
(define %export-target (tmp-path "export/captured.scm"))
(check-equal "export-dock-settings! returns the path it wrote"
             %export-target
             (export-dock-settings! %export-cfg #:target %export-target))
(check "the exported settings file exists"
       (file-exists? %export-target))
(check "the exported file carries the text"
       (> (stat:size (stat %export-target)) 0))
(check-matches "the default export lands under the state directory"
               "exported-settings\\.scm$" (export-dock-settings! %export-cfg))

;; A mirror exports the source setting rather than copying the source's items.
(check-matches "a mirror exports dock-mirror-of"
               "\\(define dock-mirror-of \"settings-games.scm\"\\)"
               (dock-settings-scm %mirror-dock))

;; =============================================================================
;; The item presets: swap, uptime and load average
;; =============================================================================

(check-equal "uptime is written as the two units that matter"
             '("0m" "1h 2m" "3d 11h" "1d 0h")
             (map format-uptime (list 0 3725 (+ (* 3 86400) (* 11 3600)) 86400)))

(check-equal "the swap preset is a gauge of the swap file"
             '(dynamic "Swap" #t 100 "%")
             (let ((item (swap-item)))
               (list (dock-item-type item) (dock-item-name item)
                     (dock-item-meter? item) (dock-item-max item)
                     (dock-item-unit item))))
(check-equal "the swap preset polls a named procedure"
             "get-swap-value"
             (dock-item-poll-name (swap-item)))
(check-equal "the swap preset can be a text item"
             "get-swap-percent"
             (dock-item-poll-name (swap-item #:meter? #f)))

(check-equal "the uptime preset is a text item"
             #f
             (dock-item-meter? (uptime-item)))
(check-equal "the uptime preset polls a named procedure"
             "get-uptime-text"
             (dock-item-poll-name (uptime-item)))

(check-equal "the load preset is a gauge"
             '(dynamic "Load" #t 8 "")
             (let ((item (load-item)))
               (list (dock-item-type item) (dock-item-name item)
                     (dock-item-meter? item) (dock-item-max item)
                     (dock-item-unit item))))
(check-equal "the load preset's ceiling can be the core count"
             16 (dock-item-max (load-item #:max 16)))
(check-equal "the load preset can be a text item"
             "get-load-text"
             (dock-item-poll-name (load-item #:meter? #f)))

;; The clock's reading is a strftime template; the default keeps the named
;; poller, so an exported settings file still writes (clock-item) back.
(check-equal "the default clock keeps its named poller"
             "get-clock-text"
             (dock-item-poll-name (clock-item)))
(check-string "a clock with its own template still has a reading"
              (let ((fn (dock-item-poll-fn (clock-item #:format "%H:%M"))))
                (fn)))
(check-equal "the clock's template is the reading a screen reader gets"
             (format #f "~a" (strftime "%H:%M" (localtime (current-time))))
             (let ((fn (dock-item-poll-fn (clock-item #:format "%H:%M"))))
               (fn)))

;; The battery is read from a named power supply, and can be a gauge.
(check-equal "the battery preset keeps the named default device"
             "get-battery-status"
             (dock-item-poll-name (battery-item)))
(check-equal "a battery gauge polls the percentage"
             "get-battery-value"
             (dock-item-poll-name (battery-item #:meter? #t)))
(check "a battery on another device polls an anonymous reader"
       (eq? 'anonymous
            (let ((name (dock-item-poll-name (battery-item #:device "BAT1"))))
              (if (string=? name "anonymous procedure") 'anonymous 'named))))
(check-equal "a battery gauge carries the percentage unit"
             '(100 "%")
             (let ((item (battery-item #:meter? #t)))
               (list (dock-item-max item) (dock-item-unit item))))

;; The new widgets are presets, so the Preferences window can add them by name.
(check-equal "swap, uptime and load are presets"
             '("dynamic:Swap" "dynamic:Uptime" "dynamic:Load")
             (map dock-item-key
                  (list (preset-launcher 'swap) (preset-launcher 'uptime)
                        (preset-launcher 'load))))

;; An exported settings file writes them back as the presets they are, so the
;; round trip does not lose the item to a lambda nobody can read.
(define %preset-export-cfg (tmp-path "presets/settings.scm"))
(configure-dock! #:config-path %preset-export-cfg
                 #:items (list (swap-item) (uptime-item) (load-item #:max 16)))
(define %preset-export-text (dock-settings-scm %preset-export-cfg))
(check-matches "the export writes a swap preset by name"
               "\\(swap-item #:poll-interval 5000 #:hover-animate\\? #f\\)"
               %preset-export-text)
(check-matches "the export writes an uptime preset by name"
               "\\(uptime-item #:poll-interval 60000 #:hover-animate\\? #f\\)"
               %preset-export-text)
(check-matches "the export writes a load preset with its ceiling"
               "\\(load-item #:poll-interval 5000 #:hover-animate\\? #f #:max 16\\)"
               %preset-export-text)

;; =============================================================================
;; Poller names (for the "why is this item here" inspector)
;; =============================================================================

(check-equal "a defined poller reports its name"
             "get-clock-text" (dock-item-poll-name (clock-item)))
(check-equal "an anonymous poller says so"
             "anonymous procedure"
             (dock-item-poll-name (dynamic-item #:poll-fn (lambda () "x"))))
(check-equal "an item that does not poll has no poller name"
             "" (dock-item-poll-name (app-item #:name "A")))

;; =============================================================================
;; Summary
;; =============================================================================

(format (current-error-port) "1..~a\n" %total)
(if (zero? %failed)
    (begin (format #t "# all ~a Scheme assertions passed\n" %total) (exit 0))
    (begin (format (current-error-port) "# ~a of ~a Scheme assertions failed\n"
                   %failed %total)
           (exit 1)))
