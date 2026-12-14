#
# spec file for package lambdock
#
# Copyright (c) 2026 SUSE LLC and contributors
#
# All modifications and additions to the file contributed by third parties
# remain the property of their copyright owners, unless otherwise agreed
# upon. The license for this file, and modifications and additions to the
# file, is the same license as for the pristine package itself (unless the
# license for the pristine package is not an Open Source License, in which
# case the license is the MIT License). An "Open Source License" is a
# license that conforms to the Open Source Definition (Version 1.9)
# published by the Open Source Initiative.

# Please submit bugfixes or comments via http://bugs.opensuse.org/
#

Name:           lambdock
Version:        2.4.2
Release:        0
Summary:        Wayland desktop dock customizable with GNU Guile Scheme
License:        MIT
URL:            https://github.com/jjba23/lambdock
Source0:        %{name}-%{version}.tar.gz
BuildRequires:  cargo
BuildRequires:  gcc
BuildRequires:  gettext
BuildRequires:  pkgconfig
BuildRequires:  pkgconfig(glib-2.0)
BuildRequires:  pkgconfig(gdk-pixbuf-2.0)
BuildRequires:  pkgconfig(gtk4)
BuildRequires:  pkgconfig(gtk4-layer-shell-0)
BuildRequires:  pkgconfig(guile-3.0)
BuildRequires:  pkgconfig(wayland-client)
BuildRequires:  pkgconfig(wayland-protocols)
BuildRequires:  pkgconfig(x11)
BuildRequires:  rust
# The shared libraries are rpm's to name: its ELF dependency generator writes the
# soname requires, and the package that provides one is called libgtk-4-1 on
# openSUSE and gtk4 on Fedora.  The two here are the runtime pieces that carry no
# soname.
Requires:       guile
Requires:       hicolor-icon-theme

%description
Lambdock is a Wayland-native desktop dock built with GTK4,
gtk4-layer-shell, and GNU Guile Scheme.

It provides dynamic Wayland top-level window tracking,
multi-monitor support, configurable application launchers,
smooth auto-hide animations, GTK CSS themes, hot-reloading,
multiple dock instances, and an embedded Guile Scheme runtime
with an optional interactive REPL.

Lambdock is designed for Wayland compositors implementing the
wlr-layer-shell protocol, including Sway, Hyprland, River,
Wayfire, Niri, and other compatible compositors.

%prep
%autosetup

%build
# rpm 4.20 and later extract into a per-package build directory and leave the
# working directory there; older versions leave it one level above.
[ -d %{name}-%{version} ] && cd %{name}-%{version} || true
cargo build --offline --locked --release

%install
[ -d %{name}-%{version} ] && cd %{name}-%{version} || true
cargo run --offline --locked -p xtask -- install --prefix /usr --destdir %{buildroot}
%find_lang %{name}

%check
[ -d %{name}-%{version} ] && cd %{name}-%{version} || true
# gdk-pixbuf registers its loaders from a post-install script that a build root
# never runs, so the two tests that encode and decode a PNG find no loader.  They
# are the only two that need one, and the dock itself gets its loaders from the
# system it runs on, so the check runs the other 321 and says which two it left.
cargo test --offline --locked -- \
  --skip a_wide_picture_decodes_to_a_square_preview \
  --skip only_plausible_images_deserve_a_thumbnail

%files -f %{name}.lang
%license LICENSE
%doc README.org NEWS.org
%{_bindir}/lambdock
%{_datadir}/applications/org.jointhefreeworld.lambdock.desktop
%{_datadir}/metainfo/org.jointhefreeworld.lambdock.metainfo.xml
%{_datadir}/icons/hicolor/scalable/apps/lambdock.svg
%dir %{_datadir}/guile
%dir %{_datadir}/guile/site
%dir %{_datadir}/guile/site/3.0
%{_datadir}/guile/site/3.0/lambdock

%changelog
* Mon Dec 14 2026 Josep Bigorra <jjbigorra@gmail.com> - 2.4.2
- Two settings described one hover, and one of them could lie: a settings file that named `dock-hover-style 'none` left `dock-hover-animate?` answering `#t`, so the dock drew no magnification while its own getter said it magnified. The loader folds the pair into one answer now -- a dock whose style is `'none` reports `#f` -- and keeps the curve beside it, so switching the magnification off and on again returns the style the file named instead of falling back to the fisheye. The Preferences dropdown and the settings file were given the tests they were missing: the four symbols in the order the window reads and writes them, the dock's default as the first row (an unknown name is the animation the dock draws, not a still row), one control per setting, no symbol offered by two rows, and a pointer swept across an eight-icon row asserting that none of the three curves spreads it wider than the room the surface reserved for a hover.
* Mon Dec 14 2026 Josep Bigorra <jjbigorra@gmail.com> - 2.4.1
- A page for the hover. The guide now has a Hover magnification section: what `dock-hover-style`'s four answers look like, which one to pick, that a look turns the magnification on or off but never chooses the curve, that an item can opt out with `#:hover-animate? #f`, and that reduced motion wins. The configuration page gained a section with the four values and the REPL calls, and the REPL, theming, internals, comparison-table, vision and developer pages name the style where they used to name only the fish-eye. Three long-standing defects went with the edit: a Wikipedia link and two comparison-table cells a bulk rewrite had left as "the shelf look", and a developer-guide reference to a reader function the previous release replaced.
* Mon Dec 14 2026 Josep Bigorra <jjbigorra@gmail.com> - 2.4.0
- Hover magnification is three animations now, picked with `dock-hover-style`: `'fisheye` is the bell the dock has always drawn and stays the default, `'spotlight` grows only the icon under the pointer and leaves the ones beside it at rest, and `'swell` grows a whole block of the row before easing back. `'none`, like `dock-hover-animate? #f`, stops the magnification. The Preferences window's Hover magnification switch is a dropdown of the four answers, `set-dock-hover-style!` changes a running dock from the REPL, `configure-dock!` takes `#:hover-style`, and the exported settings file writes back the style the dock is drawing. Every style is the same transform-per-icon work, so a hover still costs what it did.
* Fri Dec 11 2026 Josep Bigorra <jjbigorra@gmail.com> - 2.3.14
- Restore the accented letters, em dashes and emoji the previous release re-encoded as question marks; maak 1.6.11 reads and writes a file as UTF-8, so the next release keeps them.
* Fri Dec 11 2026 Josep Bigorra <jjbigorra@gmail.com> - 2.3.13
- guile-dokgen 0.26.0: the reference this repository publishes is generated by a page that opens in about an eighth of the time it did, says where the reader is, and fits the map of a library to the page.
* Mon Dec 07 2026 Josep Bigorra <jjbigorra@gmail.com> - 2.3.12
- Pin Guix master and the channel that carries jointhefreeworld 2.0.14, and relock the flake inputs.
* Wed Dec 02 2026 Josep Bigorra <jjbigorra@gmail.com> - 2.3.11
- The channel is pinned at jointhefreeworld 2.0.10, which carries guile-dokgen 0.23.8: a reference page asks for its manual's index once for the page rather than once per definition.
* Wed Dec 02 2026 Josep Bigorra <jjbigorra@gmail.com> - 2.3.10
- Every asset ~dokgen~ writes is copied beside the chapter, so a published API reference no longer 404s on ~dokgen-index.json~ and ~dokgen-mermaid.js~.
* Wed Dec 02 2026 Josep Bigorra <jjbigorra@gmail.com> - 2.3.9
- Builds against Guix master at ecbebf72 and the channel that carries jointhefreeworld 2.0.9; nothing else changed.
* Mon Nov 30 2026 Josep Bigorra <jjbigorra@gmail.com> - 2.3.8
- The release logic is one ritual, the same in every project: `maak release' writes the copies, the notes, the commit, the tag, the push and the release on the forge.
* Mon Nov 30 2026 Josep Bigorra <jjbigorra@gmail.com> - 2.3.7
- Continuous integration: every pull request now runs the suite on Byggsteg

* Mon Nov 30 2026 Josep Bigorra <jjbigorra@gmail.com> - 2.3.6
- The badges are the crystal-glass set of ggg 2.4.0
* Sun Nov 29 2026 Josep Bigorra <jjbigorra@gmail.com> - 2.3.5
- Pin the jointhefreeworld channel at its v2.0.2 revision
- New upstream release: the packaging is checked on the distributions it names
- The spec names no libraries (rpm's ELF generator writes the soname requires),
  finds its source directory on rpm 4.20 and later, and lists the icon the
  installer writes
- scripts/distro-build.sh builds and installs the package on six distributions
* Wed Oct 28 2026 Josep Bigorra <jjbigorra@gmail.com> - 0.15.0
- The project is licensed under the MIT License instead of the GPL-3.0-or-later
- Stacks drop the fan view; the icon grid and the list remain, and a settings
  file that still says 'fan reads back as the grid
- Internal pass over the C side for state and memory safety, with the launchpad,
  the preferences window and the dock pieces rebuilt around explicit models
* Tue Oct 27 2026 Josep Bigorra <jjbigorra@gmail.com> - 0.13.3
- The launchpad shows one tile per application again, and a tile whose
  application is installed more than once offers which copy to start
- The launchpad backdrop is denser, so its labels read over a busy desktop
* Mon Oct 26 2026 Josep Bigorra <jjbigorra@gmail.com> - 0.13.2
- Right-click menu offers browser and music player actions for those apps
* Mon Oct 26 2026 Josep Bigorra <jjbigorra@gmail.com> - 0.13.1
- Copy data/ into the container build so the image builds again
* Mon Oct 26 2026 Josep Bigorra <jjbigorra@gmail.com> - 0.13.0
- Keyboard and screen-reader accessibility with a reduce-motion setting
- Rebuilt stack fan with live thumbnails in the fan, grid and list views
- Configurable launchpad tiles, columns and frosted backdrop with a close button
- Roomier preferences window with exact-value spin buttons
