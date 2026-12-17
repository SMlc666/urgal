# Windows x86 code-page canary

Run `./tools/runtime_compare/windows_codepage/run.ps1` on the Windows
runner. It builds an asset-free x86 executable without an embedded
manifest, then copies the identical bytes to two fresh paths. Only
the second path gets an external `ja-JP` Fusion manifest. The probe
reports the Windows ANSI code page, DBCS system metric, CP_ACP lead
byte table entries, and a generated CP932 character conversion. It then
compares ANSI and Unicode GDI ink using the same DIB and a verified
Japanese font. The Unicode reference must be nonblank and differ from
a question mark, a noncharacter, and the font's default character.
`gdi_available=0 gdi_match=0` means the native drawing control was
unavailable, not that ANSI text matched.

The Windows contract verifies receipt format, not that the compatibility
manifest works. The sufficient result for these specific API checks is
`acp=932 dbcs=1 cpinfo=1 max_char_size=2 lead82=1 leade0=1 fixture=1`.
A valid successful GDI control additionally reports
`gdi_available=1 gdi_match=1`. Neither result establishes that the
original game initializes Delphi or selects fonts the same way.
The gameplay job is unchanged. The canary uses fonts already installed on the runner and does not
change system settings, install fonts, or access game files.

References: [Fusion application manifest](https://learn.microsoft.com/en-us/windows/win32/sbscs/application-manifests#activecodepage),
[DBCS system metric](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-getsystemmetrics),
and [GetCPInfo](https://learn.microsoft.com/en-us/windows/win32/api/winnls/nf-winnls-getcpinfo).
