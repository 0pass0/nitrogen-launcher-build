# Licensing map

Nitrogen is **source-available, not open source**. You may read it, run it, study
it, change it and share it, including at work. You may not ship a product that
competes with it.

This file says exactly which licence applies to which file. Read it before you
reuse anything.

## The default: PolyForm Shield License 1.0.0

Every file in this repository is under the **PolyForm Shield License 1.0.0**
(`LICENSE`) unless an exception below says otherwise.

In plain terms, quoting the licence:

> Any purpose is a permitted purpose, except for providing any product that
> competes with the software or any product the licensor or any of its
> affiliates provides using the software.

> Goods and services compete even when they provide functionality through
> different kinds of interfaces or for different technical platforms. …
> Goods and services compete even when provided free of charge. If you market a
> product as a practical substitute for the software or another product, it
> definitely competes.

So: use it at home, use it at work, fork it, change it, publish your changes,
teach with it, build internal tools with it. Do not repackage it, rebrand it, or
ship it as a browser — or as the browser inside another product — and sell it,
including giving it away free as a substitute for Nitrogen.

The licence also grants a patent licence, requires anyone redistributing to pass
on these terms, and ends if you sue over patents. It is not approved by the Open
Source Initiative, and distributions such as Debian and Fedora will not package
it. That is the intended trade-off, not an oversight.

## Exceptions

These files are **not** under the PolyForm Shield licence. Each keeps the licence
its own header or upstream states.

| Path | Licence | Why |
|---|---|---|
| `desktop/gecko-spike/nsWindowsWMain.cpp` | MPL-2.0 | Modified copy of Mozilla's file of the same name. Header must not be removed. |
| `desktop/gecko-spike/installer/Makefile.in` | MPL-2.0 | Packaging makefile modelled on `browser/installer/Makefile.in`. |
| `desktop/gecko-spike/branding/configure.sh` | MPL-2.0 | Branding setup script adapted from Mozilla's branding scripts. |
| `desktop/gecko-spike/app.mozbuild` | MPL-2.0 | App build glue in Mozilla's build system. |
| `desktop/gecko-spike/build.mk` | MPL-2.0 | App build glue. |
| `desktop/gecko-spike/moz.configure` | MPL-2.0 | App configure glue. |
| `desktop/gecko-spike/installer/moz.build` | MPL-2.0 | App build glue. |
| `desktop/gecko-spike/chrome/chrome.manifest` | MPL-2.0 | Chrome registration, adapted from Mozilla's manifest format. |
| `desktop/gecko-spike/components/components.manifest` | MPL-2.0 | Component registration. |
| `desktop/gecko-spike/components/NitrogenStartup.sys.mjs` | MPL-2.0 | Written for Nitrogen but explicitly modelled on Gecko's `BrowserContentHandler`; kept MPL to stay on the safe side. |
| `licenses/MPL-2.0.txt` | MPL-2.0 | Reference copy of the licence text. |
| `desktop/extension/vendor/jszip.min.js` | MIT **or** GPL-3.0 (dual) | Third-party. Nitrogen uses MIT. Text: `desktop/extension/vendor/LICENSE-jszip.txt`. |
| `desktop/extension/vendor/xlsx.full.min.js` | Apache-2.0 | Third-party. Text: `desktop/extension/vendor/LICENSE-sheetjs.txt`. |
| Gecko and GeckoView themselves | MPL-2.0 | Not stored here. Fetched at build time, embedded in the product. |
| Gradle, AGP, Kotlin, AndroidX, Inno Setup, appimagetool | Their own licences | Build-time and platform dependencies. |

Nothing in `LICENSE` relicenses any exception above, and nothing here reduces the
rights a recipient has in MPL-2.0 code.

Every other file — including the whole of `desktop/engine/`,
`desktop/extension/` (except `vendor/`), `desktop/scripts/`, `desktop/isolation/`,
`desktop/native-file-manager/`, `android/`, the desktop UI in
`desktop/gecko-spike/chrome/content/`, `desktop/gecko-spike/defaults/`, and
`desktop/android/` — is Nitrogen-authored and under the PolyForm Shield licence.

## Gecko modifications

The desktop browser is built from Mozilla Gecko. Gecko is MPL-2.0, and MPL-2.0 is
file-level copyleft: the files Nitrogen changes stay MPL-2.0 and their source
must be available to anyone who receives the binary.

The build applies these changes to a freshly fetched Gecko tree
(`desktop/gecko-spike/ci/build-spike-windows.ps1`):

1. `moz.build` (repository root) — appends `DIRS += ["nitrogen-spike"]`.
2. `services/settings/dumps/gen_last_modified.py` — adds `nitrogen-spike` to the
   list of applications the dump generator accepts.
3. `toolkit/library/moz.build` — adds `propsys` beside `oleaut32`, because
   `xul.dll` calls `PropVariant*` and `Variant*`.

Those three files remain MPL-2.0. Their modified source is reproducible by
applying the build script's edits to the pinned revision:

```
5836a062726f715fda621338a17b51aff30d0a8c
```

from https://github.com/mozilla/gecko-dev.

The combination of Nitrogen code with Gecko is a "Larger Work" under MPL-2.0
§3.3, which permits distribution "under terms of Your choice, provided that You
also comply with the requirements of this License for the Covered Software".
`LICENSE` is that choice for the Nitrogen files; MPL-2.0 continues to govern the
Mozilla files and the rights recipients have in them.

## Why not a plain open-source licence

A permissive licence (MIT, Apache-2.0) would let anyone sell a rebranded
Nitrogen, which is exactly what this project does not want. A copyleft licence
(GPL, AGPL) would still allow selling, and would force every downstream
modification to be published. PolyForm Shield allows the use and the sharing
while blocking the competing product.

If the goal ever changes to "no commercial use at all", the licence to use is
**PolyForm Noncommercial 1.0.0**. Replace `LICENSE` and this file's first
section; nothing else changes. It is stricter: it also forbids a business using
Nitrogen for its own work.

## Adding files

New files authored by the Nitrogen project are covered by `LICENSE`
automatically; no header is required, though the short header used in the UI
files is welcome. If you copy code from a project under a different licence, add
it to the exceptions table and keep its notice. Do not add an MPL-2.0 header to a
Nitrogen-authored file, and do not remove one from a Mozilla-derived file.

`desktop/scripts/test_licenses.py` enforces this map in CI.
