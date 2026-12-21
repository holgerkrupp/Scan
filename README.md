Native macOS scanning app with direct USB support for Fujitsu ScanSnap and
fi-series document scanners, including legacy models and the ScanSnap
iX1300, iX1400, iX1500, and iX1600.

# Scanner Compatibility List

Help us expand support! [Click here to submit your scanner report](https://github.com/holgerkrupp/Scan/issues/new?template=scanner_report.yml).
| Brand & Model | Scanner Status | Hardware Button | Notes |
| :--- | :--- | :--- | :--- |
| Fujitsu ScanSnap S1300 | 🟢 Working | 🟢 Working | |
| Fujitsu ScanSnap S1500M | 🟢 Working | 🟢 Working | |
| Epson Perfection 3170 | 🟢 Working | ⚪ Not tested | Via Image Capture with Epson's ICA driver 5.8.23 |

## Building

Signing uses the team set in `Config/Shared.xcconfig`. To build with your own
Apple Developer team, copy `Config/Local.xcconfig.example` to
`Config/Local.xcconfig` (ignored by git) and set `DEVELOPMENT_TEAM` there.
Leave the team in Xcode's Signing & Capabilities pane untouched: choosing one
there writes it into the project file, which overrides the configuration files.

`scripts/install.sh` builds the Release configuration and copies `Scan.app` to
`/Applications`. Set `INSTALL_DIR` to install somewhere else.

## OCR, document names and destination

**Documents profile.** The first profile, **Documents (best quality)**, is
made for paper documents: both sides at 300 dpi, **Automatic** color, blank
pages removed, pages straightened to the sheet and turned upright, and a
searchable PDF named `{docdate} {type} {subject} {person}`, whose text is
read in English, German, French and Spanish (the Mac's language first). Existing
installations get it once at the top of their profiles; the profile in use
stays selected, and a deleted Documents profile is not added again.

**OCR with ocrmypdf.** Settings ▸ Language and the inspector's
**Language / OCR** section choose the OCR language (German, English, French,
Spanish, Italian, Dutch, Polish or Portuguese; the Mac's language until
another is picked) and switch on **Run OCR
(ocrmypdf) after scanning**. Every exported PDF is then passed to the
[`ocrmypdf`](https://ocrmypdf.readthedocs.io) command-line tool
(`brew install ocrmypdf`), which adds a text layer. The result is
written next to the PDF and swapped in only when ocrmypdf succeeds, so a
failed run never damages a scan. **OCR engine** picks the recognizer:
Tesseract, or Apple Live Text through the
[`ocrmypdf-appleocr`](https://github.com/mkyt/OCRmyPDF-AppleOCR) plugin
(installed into ocrmypdf's own Python environment, for example
`pipx inject ocrmypdf ocrmypdf-appleocr`), which reads mixed layouts and
accented text better. **Automatic** uses Live Text when the plugin is
installed and Tesseract otherwise. When Live Text does not answer in time,
as happens while macOS prepares its recognition models after an update, the
PDF is recognized with Tesseract instead. The engine applies to **PDF**
exports: a **Searchable PDF** already carries the text Vision recognized
while exporting, and ocrmypdf leaves pages with text alone. Scan looks for the tool in
`/opt/homebrew/bin`, `/usr/local/bin`, `/opt/local/bin`, `/usr/bin` and
`~/.local/bin` (pipx), or at the path set in Settings ▸ Language; the
sandboxed app reaches these folders through read-only exceptions in
`Scan.entitlements`.

**Document names.** The filename template knows the token `{name}` next to
`{date}`, `{time}`, `{page}` and `{side}`. It is a short title that Apple
Intelligence proposes on the Mac (FoundationModels, nothing leaves the
machine) from the text Vision reads on the first pages. Without Apple
Intelligence the token becomes `Scan`. The default template is now
`{date}-{time}-{name}`, with dates written as `2026-10-08` and times as
`21-48-00`; profiles still on the previous default are moved over once, and
templates you wrote yourself are kept.

The template also knows `{docdate}`, `{sender}`, `{type}`, `{subject}` and
`{person}`, for names such as `{docdate} {sender} {type} {subject}`:

- `{docdate}` is the date the document was written. The dates in its text are
  scored: one after a place ("Berlin, den …", "Lyon, le …", "Madrid, a …") or
  a label such as "Rechnungsdatum" wins, due dates, birth dates and periods
  are set aside. It works in all the OCR languages (German, English, French,
  Spanish, Italian, Dutch, Portuguese, Polish) and with Japanese dates. When
  no date qualifies, it is the scan date.
- `{sender}`, `{type}` and `{subject}` are read by Apple Intelligence on the
  Mac. Only words that are written in the document are kept, so a model
  that invents a word cannot put it in a file name. Without Apple
  Intelligence they stay empty.
- `{person}` is the first entry of the **People** list (Settings ▸ Language)
  whose name appears in the text, e.g. `Anna = Anna Schmidt, Schmidt Anna`.

**Date format** and **Time format**, next to the template, shape `{date}`,
`{docdate}` and `{time}` with `DateFormatter` patterns, such as `dd.MM.yyyy`
or `yyyyMMdd`; they are kept per profile and default to `yyyy-MM-dd` and
`HH-mm-ss`.

**One file per sheet.** For PDF output, the **Export** picker can also write
one PDF per sheet, with its front and back together, for a stack of
unrelated single-sheet documents scanned in duplex. A side whose other side
was blank and removed makes a file of its own, and `{page}` is the sheet
number.

**Naming separate files.** In the profile's **File name** section, choose
**Content analysis** when a scan produces separate PDFs or images.

- **Per file** reads each output file independently. A duplex PDF saved
  per sheet uses its front and back together. Saving per page gives each
  side its own title, document date and other fields.
- **Once per batch** reads up to the first three pages of the stack and
  reuses the same document fields for all files. Use this for one long
  document saved as separate pages. A template like `{name}-{page}`
  keeps the pages in order.

Fresh profiles default to **Per file**. Previously saved profiles keep
**Once per batch**, and copies inherit their source profile's choice.
A combined PDF always uses one analysis. Templates without content fields
skip filename analysis. The setting does not affect searchable PDF text.

**Destination.** The default saving location is set in **Settings ▸ Saving**.
In the inspector's **Destination** section a profile can have its own folder
instead (**Choose…**, or **Use Default** to go back). Folders are kept across
launches as security-scoped bookmarks.

**Subfolders.** Use `/` in a profile’s filename template to create folders
under the selected destination. For example, `Archive/{sender}/{subject}`
can produce `Archive/Stadtwerke/Water-Gas.pdf`. Choose **Per file** to sort
a stack by sender. Scan saves a first copy in the destination while it
reads the document to determine the folder.

Leading, trailing and repeated slashes are ignored. Slashes in token values
or date formats become hyphens. Scan skips empty folder names and uses
`Scan` for an empty filename. If the sender is missing in the example,
the file goes directly into `Archive`. Duplicate names are numbered within
each folder. Existing templates with slashes follow these rules on the next
export. Previously saved files stay where they are.

**Email.** With **Attach to a new email** on, every save of that profile opens
a message in the default mail app with the files attached. Scan does not send
it.

**Scanner details.** Double-click a scanner in the sidebar (or use **Show
Details…** in its context menu) for its identity, driver and model profile,
capabilities, hardware-button support and the USB registry properties, read
without opening the device. **Copy Details** puts them on the clipboard for a
bug report. The sheet shows a photo of the model: a freely licensed one for
the S1500 and iX500 (credited in the sheet), or one you drop in or choose.
Scan requires the libusb library. If necessary, this can be installed via 
Homebrew using the Terminal command `brew install libusb`.

## Shortcuts and automation

Scan publishes three App Intents to Shortcuts and Siri: **Scan Document**,
**Refresh Scanners**, and **Open Scan**. The scan action lets a shortcut choose
from the profiles saved in Scan, always exports the captured pages, and returns
the resulting files to the next shortcut action. It saves to the profile's
folder, or the default saving location, so select the folder once in the app
before automating scans.

The same actions are also available from the app's **Scan** menu: Scan Document
(Command-Return), Quick Look Selected Page (Command-Y), Export Pages
(Command-Shift-E), and Refresh Scanners (Command-Shift-R).

## Hardware button / one-touch scanning

Supported scanners use the physical Scan button by default; turn off **Use
physical Scan button** in Settings to opt out. The setting persists and
supports a global profile, per-scanner profile and destination overrides,
optional launch at login, reconnect retry, and completion/failure
notifications. Native Fujitsu button polling is validated on the S1500, S510M,
iX500, iX1600, S1300 and S1300i. The S300 and S300M report their buttons
experimentally and do not start a scan on a button press. Image Capture
button delivery depends on macOS assigning Scan as the scanner's button target.

## Reviewing pages

The page grid behaves like the Finder's icon view. Click a page to select it
and give the grid keyboard focus (Tab also reaches it when keyboard navigation
is enabled in System Settings); the arrow keys, Home and End then move the
selection, Space opens the selected page in Quick Look, and a click on empty
space clears the selection. The slider next to "Reveal in Finder" sets the
thumbnail size.

## Automatic alignment

ScanSnap Home straightens sheets and crops away their edges in software; the
scanners themselves only trim the page length (the iX-series reports no
hardware deskew or crop in its capability page). Scan does the same with the
**Deskew and crop to page** option in the Processing section of a profile,
applied to every page on export, and with **Edit > Auto-Align Page**
(Command-Shift-L, also in a page's context menu) for a selected page. The
separate **Crop to content** option trims the paper margins down to the
printed content afterwards, for receipts and clippings.

A feeder's backing is often nearly as bright as the paper, so the sheet's
edges are measured directly where the backing ends: 81 scan lines per side,
a line fitted through them, and the shadow along the edge skipped. The page
is rotated by the median tilt of the sides found. With three or four sides
the whole sheet is kept and everything outside it is whited out, so no paper
is cut off; narrow documents such as receipts are cropped to their own width.
Otherwise Vision's document segmentation supplies the outline, cropped to the
largest rectangle inside the straightened sheet minus a small margin; and
when neither finds the sheet, the tilt is estimated from the content (the
angle at which the rows of dark pixels line up best). A cropped sheet within
2.5% of a standard size (A3 to A6, Letter, Legal) is set on that size
exactly, as ScanSnap Manager does. A document fed in Fujitsu's carrier sheet
is recognised by the carrier's black band and row of blocks and cropped out
of it.

## Reviewing and processing pages

Scanning produces an intermediate result that you refine before exporting.
The app keeps every raw scan for the review session and shows processed
renditions in the page grid: the profile's processing options (deskew and
crop, crop to content, whiten paper, paper cleanup, automatic orientation,
blank-page removal) are applied to each page as it arrives, in the
background, and re-applied to all pages whenever an option changes. Blank
pages are hidden rather than deleted and reappear when blank-page removal is
switched off; the header shows how many are hidden. Rotate and Auto-Align
from the Edit menu are per-page adjustments layered on top of the profile.
Export writes exactly the pages you see, applying only the output
resolution and compression. The session ends with Clear or the next scan.

## Paper tone and blank pages

The iX-series delivers plain paper as light gray (about 230–245 of 255 on
the iX1600 depending on the paper, with the scanner's built-in gamma curve
about ten levels lighter than a downloaded linear table). **Whiten paper**
in the Processing section measures each page's paper level and stretches it
to white while black stays black; pages whose overall tone is not paper, such
as photos, are left alone. Blank-page removal judges ink relative to the same
paper level (with the sheet's edge excluded), so a blank page is recognised
whatever gray the scanner makes of it, and a dark page is never treated as
blank.

## Native USB support

The native Fujitsu USB backends recognize the following models:

| Scanner | USB product ID | Status |
| --- | --- | --- |
| ScanSnap S300 / S300M (epjitsu, experimental) | `0x1156` / `0x117f` | ADF acquisition implemented (gray and line art converted from color); hardware validation and button support remain experimental |
| ScanSnap S1300 (epjitsu) | `0x11ed` | Validated on hardware for automatic, color, grayscale and line-art scanning, 150/200/300/600 dpi and one-touch scanning. Gray and line art are converted from color in software |
| ScanSnap S1300i (epjitsu) | `0x128d` | Validated on hardware (AC power): duplex color at 300 dpi, multi-sheet batches with automatic page length, firmware upload after power-on, Scan button and one-touch scanning. Gray and line art are converted from color in software, also checked on hardware |
| ScanSnap S500 / S500M | `0x10fe` / `0x1135` | Protocol profile (S1500 command flow), not yet validated on hardware |
| ScanSnap S510 / S510M | `0x1155` / `0x116f` | Validated on S510M hardware: duplex color at 300 dpi; optional buffer-page rejection and BGR interlace handled |
| ScanSnap S1500 / S1500M | `0x11a2` | Validated on hardware |
| ScanSnap iX500 | `0x132b` | Validated on hardware: simplex/duplex, color/gray/line-art, 150–600 dpi, multi-sheet batches with automatic length detection, scanner buffering, hardware JPEG, empty feeder |
| ScanSnap iX500EE | `0x13f3` | iX500 profile with its own product ID (SANE applies the iX500 rules to it), not yet validated on hardware |
| ScanSnap iX1300 | `0x162c` | Inherits the iX1600 profile (SANE: generic flow, working), U-turn ADF only, not yet validated on hardware |
| ScanSnap iX1400 | `0x1630` | Inherits the iX1600 profile (the iX1600 without touchscreen and Wi-Fi), not yet validated on hardware |
| ScanSnap iX1500 | `0x159f` | Inherits the iX1600 profile (same generation and command flow), not yet validated on iX1500 hardware |
| ScanSnap iX1600 | `0x1632` | Validated on hardware (firmware 0V00): duplex/simplex color, native gray and line-art, 150–600 dpi incl. 400, multi-sheet batches with automatic length detection, scanner buffering, hardware JPEG, 256 KiB reads, hopper check, empty feeder |
| ScanSnap fi-5110EOX / EOX2 / EOX3 / EOXM | `0x1096` / `0x10e6` / `0x10f2` | Protocol profile (S1500 command flow), not yet validated on hardware |
| fi-5110C, fi-5120C / fi-5220C | `0x1097`, `0x10e0` / `0x10e1` | Protocol profile (S1500 command flow), not yet validated on hardware; fi-5220C via ADF only |
| fi-5530C / fi-5530C2 | `0x10e2` / `0x114a` | Protocol profile (S1500 command flow), not yet validated on hardware |
| fi-6110, fi-6130 / fi-6130Z, fi-6140 / fi-6140Z | `0x11fc`, `0x114f` / `0x11f3`, `0x114d` / `0x11f1` | Protocol profile (S1500 command flow), not yet validated on hardware |
| fi-6230 / fi-6230Z, fi-6240 / fi-6240Z | `0x1150` / `0x11f4`, `0x114e` / `0x11f2` | Protocol profile (S1500 command flow), not yet validated on hardware; ADF only, the flatbed is not supported |

Most profiles target legacy models that Ricoh no longer supports on current
macOS: ScanSnap Home dropped the iX500 with macOS 15, and its fi Series macOS
driver covers only fi-7000 and fi-8000 models. The iX1300, iX1400, iX1500 and
iX1600 are the exception: they are also claimed here to provide the app's
direct native USB path. The
fi-5000/fi-6000 and fi-5110EOX profiles reuse the S1500 command flow with the
model notes from SANE's `fujitsu` backend:
colour interlacing is probed, the optional mode selects and the gamma table are
best effort, and native line-art widths are rounded to whole bytes. The iX100
and the fi-7000/fi-8000 models are still supported by Ricoh and are not claimed.

The iX500 uses model-specific pre-read and JPEG-table setup,
always scans in color (gray and line-art are derived in the app), and offers
two optional acquisition settings: scanner buffering (the iX500 reads the next
sheet into its own memory while the previous one is transferred) and hardware
JPEG compression (about 2 MB instead of 27 MB per A4 color page over USB).
Other Image Capture-compatible scanners continue to work through macOS’s
Image Capture backend.

### ScanSnap iX1600, iX1500, iX1400 and iX1300

The iX1600 is recognized over USB as `0x04c5/0x1632`, the iX1500 as
`0x04c5/0x159f`, the iX1400 as `0x04c5/0x1630` and the iX1300 as
`0x04c5/0x162c`. All four use the generic Fujitsu SCSI-over-USB command flow
documented by SANE (no iX500-style pre-read or JPEG quantisation table) with
the hopper check before the first feed, the scanner's built-in gamma curve
instead of a downloaded table (SANE's choice for this generation; the
built-in curve renders mid-tones noticeably lighter), and SANE's way of closing
a batch (a scanner-control cancel once the feeder is empty; the iX1600's
firmware locked up with "unexpected error" on its display when a batch ended
without it). The profile supports ADF front, back, and duplex acquisition at
150, 200, 300, 400, and 600 dpi, asks the scanner for native color, gray, or
line-art data, reads in 256 KiB chunks, and offers the same optional scanner
buffering and hardware JPEG compression as the iX500. In hardware JPEG mode the
iX1600 writes the full window height into the JPEG header and ends the data
after the last real row; the app restores the true height from the restart
markers.

The iX1600 (firmware 0V00) was validated on hardware: duplex color batches at
300 dpi with automatic length detection, native gray and line-art, 400 and
600 dpi windows, hardware JPEG, scanner buffering, 256 KiB reads, the vital
product data page, the hopper check, and the empty-feeder path. The iX1500,
iX1400 and iX1300 share the iX1600 profile because they share its generation
and command flow (SANE drives all of them with the same generic flow and
lists the iX1300 as working), but none of them has been tested with this
profile on its own hardware yet. The iX1300's straight return path is not
supported, only its regular feeder. Touchscreen-triggered scans are not
supported, and Wi-Fi scanning is supported on the iX500 only (see below). The
opt-in harness in `ScanTests/FujitsuScanSnapHardwareTests.swift` captures
pages, a command trace, and the VPD page, and can try profile variations on a
new scanner without rebuilding.

### Wi-Fi (ScanSnap iX500)

Scan also drives the iX500 over Wi-Fi, without any ScanSnap software
running. The scanner appears in the sidebar as **ScanSnap iX500 (Wi-Fi)**
once its lid is open; front and duplex feeding, color, gray and line-art at
150, 200, 300 and 600 dpi, the scanner's Scan button and its ultrasonic
double-feed sensor (Feeding & Sensors in the scanner details) are supported.

- The scanner must already be set up on the network and list this Mac among
  its registered computers, as ScanSnap's Wi-Fi setup leaves it. Scan cannot
  register a new computer yet.
- ScanSnap Home's background process (`SshResident`) holds network ports the
  scanner reports its Scan button on. Scan then shows a warning next to the
  scanner; quit that process in Activity Monitor.
- While Scan holds the scanner, it no longer answers discovery from other
  computers. After quitting and reopening Scan, the scanner takes up to a
  minute to forget the previous session and show up again.
- With the macOS firewall on, a build signed ad hoc loses its permission for
  incoming connections on every rebuild, and the scanner's replies and button
  notices are then dropped. Sign with your own development team
  (`Config/Local.xcconfig`).

Note: ScanSnap Home keeps the scanner's USB interface open exclusively while
its background process (`SshResident`) runs. Quit ScanSnap Home before using
this app with the same scanner.

Hardware validation runs are opt-in: see `ScanTests/FujitsuScanSnapHardwareTests.swift`.

The S300/S300M/S1300/S1300i are one direct bulk-USB family handled by the
experimental epjitsu backend. This protocol is separate from the Fujitsu
SCSI-over-USB backend used by the iX-series and older S1500-family drivers;
the S1300i must not be routed through that backend. The epjitsu driver
implements firmware-status, user-supplied firmware upload/checksum,
reinitialization, identity, and the common hardware-status exchange. Firmware
is model-specific (`300_0C00.nal`, `300M_0C00.nal`, `1300_0C26.nal`, or
`1300i_0D12.nal`), copyrighted, and never bundled; select it under Diagnostics.
The S300 and S300M retain their preliminary acquisition path. S1100/S1100i
are not claimed.

The S1300 and S1300i share coarse and fine calibration, tone correction,
automatic sheet length and duplex decoding in `EpjitsuS1300iAcquisition.swift`.
Both select windows and calibration headers by model, power source and
resolution. Both configure an unconfigured USB device and skip the initial
endpoint halt reset. The S1300 uses S300 geometry and limits the final USB
read to the remaining bytes, including the eight-byte trailer. The Mac
converts color scans to grayscale or line art. Both conversions have been
verified on the S1300. The S1300i uses full-size read requests
and has been validated on AC power only. Clearing its endpoint halts can leave it
unresponsive until power-cycled. The transport shares a process-wide libusb
context. For both models the button monitor completes the current status
exchange and closes its USB session before acquisition starts.

The protocol work is based on the public [SANE epjitsu backend](https://gitlab.com/sane-project/backends/-/tree/master/backend)
and its [device documentation](https://www.sane-project.org/man/sane-epjitsu.5.html),
without incorporating the GPL implementation into this MIT-licensed project.
The fixed S1300i command payloads in `Scan/EpjitsuUSB/EpjitsuProtocolTables.swift`
are the USB protocol values SANE records in `epjitsu-cmd.h` from traces of
the vendor driver.
