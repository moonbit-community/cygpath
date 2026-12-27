# Source data and notices

This distribution includes numerical mapping data and an implementation of
the newlib partition order. The notices in this directory apply in addition
to the [project license](../LICENSE).

## Character conversion

[pages.txt](pages.txt) lists each table's decimal selector, default output
word, source family and source SHA-256. A Microsoft entry identifies the
archive member, a Unicode or ICU entry identifies its text file and a Win32
entry identifies the observed sparse pairs in big-endian order. The index
records the origins of the mappings. The generated code has its own layout.

* **microsoft** derives from `CodpageFiles/<number>.txt` (at least three
  digits) in [Windows Supported Code Page Data Files](https://download.microsoft.com/download/c/f/7/cf713a5e-9fbc-4fd6-9246-275f65c0e498/Windows%20Supported%20Code%20Page%20Data%20Files.zip),
  archive SHA-256 `5074e6dd253056ba61fc6c870c9a955467855129c6ad3a51761c386b301b125a`.
  See the [Microsoft Open Specifications notice](microsoft/LICENSE.txt).
  CP29001 is excluded. The conflicting encoder entries use measured Windows
  results. CP10005 U+05B8 maps to DE, CP10008 U+2225 to A1CE, CP20924
  U+0178 to E8 and CP20269 U+0023, U+005E, U+0060, U+007E and U+00A4 to A6,
  C3, C1, C4 and A8 respectively.
* **unicode** uses the WCTABLE encoder sections of
  [WindowsBestFit](https://www.unicode.org/Public/MAPPINGS/VENDORS/MICSFT/WindowsBestFit/)
  files named `bestfit<number>.txt`. [Unicode License v3](unicode/LICENSE.txt).
* **icu** uses round trips and forward fallbacks from
  [ICU data revision 6eac2f4](https://github.com/unicode-org/icu-data/tree/6eac2f4d349d9f4a0825103bb41845d8e5ab7add/charset/data/ucm),
  files `windows-20932-2000.ucm`, `windows-20936-2000.ucm` and
  `windows-20949-2000.ucm`. Copyright (C) 2001-2002, International Business
  Machines Corporation and others. All Rights Reserved. Copyright © 2016-2024
  Unicode, Inc. [Unicode License v3](unicode/LICENSE.txt). ISO-2022-KR uses
  round trips only. Selectors 38598 and 51949 reuse 28598 and 20949.
* **win32** uses [observed Windows byte sequences](https://github.com/moonbit-community/cygpath/actions/runs/44851348435)
  for GSM 55000–55004. These pages use space for substitution and encode
  U+0040 as NUL. The CLI rejects a GSM name with no terminator in its output
  buffer.

The archived values are supplemented with 392 Windows NLS best-fit punctuation
entries and the CP932 combining marks U+3099 and U+309A (814A and 814B).
[Windows NLS comparisons](../internal/cli/nls_wbtest.mbt) use the current
host's wide-character tables. [WideCharToMultiByte](https://learn.microsoft.com/en-us/windows/win32/api/stringapiset/nf-stringapiset-widechartomultibyte)
describes the code-page and fallback conventions.

Each table in `internal/encoding/pages.mbt` starts with 256 big-endian word
indices. For a UTF-16 unit, the high byte picks a row index, the next four
bits select a block index in that row and the last four bits select the
encoded word. Identical blocks of 16 words share an index. An index is
relative to the start of the table in 32-byte units. The byte literals are
chunked at 4,096 bytes. Output words above 255 emit the high byte first.

To update one table, prepare sorted UTF-16 and encoded-value pairs as
hexadecimal words separated by a single space, one pair per line. Include
the applicable best fits and resolve source conflicts before packing. Use
`moon run --deny-warn tools/pack.mbtx -- 1252 3f pairs.txt` with the decimal
selector and hexadecimal default. The tool verifies all 65,536 lookups and
prints a replacement match arm. Update the source digest alongside the
table and run the Windows comparisons. For ICU data, use mappings tagged
`|0` or `|1` for the three EUC tables and only `|0` for selector 50225.

The GB18030-2000 range boundaries and ISCII entries derive from .NET runtime
v10.0.0 [GB18030Encoding.cs](https://github.com/dotnet/runtime/blob/v10.0.0/src/libraries/System.Text.Encoding.CodePages/src/System/Text/GB18030Encoding.cs)
(SHA-256 `a68d7511ea6f8dfee906d2461f7e1fbc35c83db05c739a51bd0d19781e0c62cc`)
and [ISCIIEncoding.cs](https://github.com/dotnet/runtime/blob/v10.0.0/src/libraries/System.Text.Encoding.CodePages/src/System/Text/ISCIIEncoding.cs)
(SHA-256 `695452ace6970942a4bc990e34fbe558be1498e1b5d92079cf7be1ff15aa0326`).
See the [.NET MIT license](dotnet/LICENSE.txt).

## Mount lookup

The 973 sorted non-identity uppercase pairs in `lib/uppercase.mbt` derive
from the [Windows 8 Upper Case Mapping Table](https://download.microsoft.com/download/c/f/7/cf713a5e-9fbc-4fd6-9246-275f65c0e498/Windows%208%20Upper%20Case%20Mapping%20Table.txt)
(SHA-256 `76a66e29298eafc744fa1e8e11c80c3de28219c70539b3fb10efbccadb6ae335`).
The full 65,536 little-endian words have SHA-256
`41c26bc7a12bdaeb26025c93118697c7e3ef81ee048b00fe5cce2a472e0e0742`.
[Microsoft notice](microsoft/LICENSE.txt).

`lib/order.mbt` implements the partition behavior of [newlib qsort](https://github.com/cygwin/cygwin/blob/b11613e477c006b2ce0332463ed07f1118260e79/newlib/libc/search/qsort.c)
for observable MSYS2 mount ties. Copyright (c) 1992, 1993 The Regents of the
University of California. All rights reserved. [BSD license](newlib/LICENSE.txt).
