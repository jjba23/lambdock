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
Version:        2.3.12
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
