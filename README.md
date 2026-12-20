# ScoreKit

ScoreKit reads sheet music from vector PDFs and transposes it on the page. It is written in Swift, runs on device and depends only on Foundation, Core Graphics and Core Text.

![Amazing Grace in A-flat major, next to the same page transposed a semitone down to G major](Documentation/amazing-grace.png)

A PDF exported from notation software stores each note as a glyph of a music font at an exact position, and draws staff lines, stems, beams and ties as vector paths. ScoreKit reads those directly, so it needs no image recognition and no machine learning.

Transposing keeps the original pages. Titles, lyrics, spacing and line breaks stay where they are. Notes move up or down, and the key signature, accidentals and chord symbols are set again. The result is a new PDF.

## Installation

```swift
.package(url: "https://github.com/liturgia-band/ScoreKit.git", branch: "main")
```

ScoreKit needs Swift 6 and iOS 17 or macOS 14.

## Usage

```swift
import ScoreKit

let document = try ScoreDocument(pdf: data)

document.keySignature                        // 4b
document.keySignature(transposedBy: -1)      // 1#

let result = try document.transpose(by: -1)  // a semitone down
try result.pdf.write(to: outputURL)

for warning in result.warnings {
    print(warning.kind, warning.pageIndex, warning.staffIndex)
}
```

Reading and transposing are synchronous, so call them off the main actor. `ScoreDocument` is `Sendable`. On a Mac a lead sheet reads in a few hundredths of a second and transposes in 0.1 to 0.2 seconds. An eight-page piano-vocal score can take two seconds.

## API

### `ScoreDocument`

| Member | What it does |
|---|---|
| `init(pdf: Data) throws(ScoreDocumentError)` | Reads the notation in a PDF. |
| `score: Score` | Everything that was read: staves, measures, notes, chords and lyrics. |
| `keySignature: KeySignature` | The key signature of the first staff. |
| `keySignature(transposedBy: Int) -> KeySignature` | The key signature after transposing by that many semitones. |
| `transpose(by: Int) throws(ScoreDocumentError) -> TranspositionResult` | The transposed PDF as `pdf`, with `warnings` for anything that did not fit. |
| `transposed(by: Int) throws(ScoreDocumentError) -> Data` | The transposed PDF alone. |
| `transpose(to: KeySignature, direction: TranspositionDirection) throws(ScoreDocumentError) -> TranspositionResult` | The score transposed so that the first key becomes exactly that key signature, moving `nearest` (at most a tritone), `up` or `down`. |
| `semitones(to: KeySignature, direction: TranspositionDirection) -> Int` | The semitones `transpose(to:direction:)` moves by. |
| `keyRegions: [KeyRegion]` | The keys of the score in order, each with the staff, x and first measure where it starts. |
| `pageSizes: [CGSize]` | The size of each page as a viewer shows it. |

Positive semitones transpose up. The interval is spelled so that the new key has the fewest sharps or flats, which makes a semitone up from B major come out as C major. Transposing by zero returns the original data.

With `transpose(to:)` the key signature passed decides the spelling of the first key, so six sharps and six flats, or C-sharp and D-flat major, are both possible. Later keys move by the same number of semitones with the fewest sharps or flats, and take the kind of accidentals of the chosen key when two spellings have as many.

### What transposing returns

Besides `pdf` and `warnings`, a `TranspositionResult` tells where things stand on the new pages, so that an app can show the PDF and keep its own overlays aligned. Positions are in the points of `PageContent`, from the top-left corner of the page.

- `chords` gives each chord symbol in the order of `Staff.chords`, with its transposed `symbol`, its `text` and the `bounds` of what was drawn.
- `staves` gives each staff's `verticalOffset`, the new `barlinePositions`, and `x(ofOriginal:)` for any other x on it.
- `keyRegions` gives the keys of the result.

### Errors

A PDF that cannot be read throws a `ScoreDocumentError`. Each case has a `description` in English.

| Case | Meaning |
|---|---|
| `unreadablePDF` | The data is not a PDF, or the file is damaged. |
| `locked` | The PDF is protected by a password. |
| `noNotation` | The pages hold no staves drawn as vector lines: a scan, a photo or plain text. |
| `unsupportedMusicFont(fontNames:)` | There are staves, but the notes use a music font the reader has no table for. |
| `cannotWriteOutput` | The transposed PDF could not be written. |

### Warnings

ScoreKit makes room when transposed notes need it. When the page has no room left, the result still comes back, and `warnings` names the page and the staff. A `TranspositionWarning` has a `kind`, a `pageIndex` and a `staffIndex`.

| Kind | Meaning |
|---|---|
| `keySignatureDoesNotFit` | The new key signature is set tighter than usual. |
| `chordsNotCleared` | Notes reach into the chord symbols above the staff. |
| `lyricsNotCleared` | Notes reach into the lyrics below the staff. |
| `directionsNotCleared` | Notes reach into dynamics or text standing on its own next to the staff. |
| `keyChangeSplitsJoinedNotes` | A tie or beam crosses a key change, and the two keys move its notes by a different number of steps. |

### The score

`document.score` has `staves`, `measures` and `diagnostics`.

- A `Measure` has its `number`, counted bar by bar from the printed measure numbers, its key and time signature, its `events` (notes and rests with onset, duration, voice, pitch and lyric syllable), its `chords` with their onsets, and its section label, volta and repeat signs.
- A `Staff` has the same content as it is placed on the page, in PDF points.
- `Staff.chords` gives each chord symbol with its `bounds` on the page.
- `diagnostics.durationMismatches` lists the measures whose note lengths do not add up to the time signature, and `diagnostics.unknownGlyphs` the music glyphs the reader did not recognise. Use them to judge how well a sheet was read.

Onsets and durations are a `Fraction` of a whole note.

### Lower layers

The layers under `ScoreDocument` are public too. `PDFContentExtractor.pages(of:)` returns every glyph and painted path in a PDF, and `ScoreReader().read(_:)` turns those pages into a `Score`. `Pitch`, `KeySignature`, `ChordSymbol` and `Transposition` work without a PDF:

```swift
let toG = Transposition(semitones: -1, from: KeySignature(fifths: -4))
ChordSymbol("Bbm7/Db")?.transposed(by: toG)  // Am7/C
```

## What it reads

- Lead sheets and piano-vocal scores, with any number of staves per system.
- Treble, bass and alto clefs, key signatures, time signatures including changes within a line, and pickup measures.
- Key changes: a key signature after a barline within a line, or at the end of a line to announce the key of the next, with the naturals that cancel the old key.
- Notes and rests with their durations, accidentals, augmentation dots, stems, beams, flags and ties, also across a line break. Cue-size notes, rhythm slashes and two voices on one staff.
- Marks on a note: staccato, tenuto, accent, marcato, fermata and breath mark.
- Chord symbols with their position in the measure, including slash chords stacked over a bar.
- Section labels, voltas, repeat signs, segno, coda, printed measure numbers and lyrics with their verse numbers.

The reader knows the glyph layout of Maestro, the music font of Finale, and of the fonts that share it. It has been checked against scores set in Maestro, Petrucci and Jazz.

## What transposing changes on the page

- Noteheads move with their stems, flags, beams, dots, ties and marks. A stem flips when the engraving rule asks for it, unless the flipped stem would run into other ink.
- Accidentals are decided again for each measure in the new key.
- New noteheads, accidentals and flags reuse the glyphs of the document. [Bravura](https://github.com/steinbergmedia/bravura) supplies a symbol only when the document has none.
- The key signature is set again. If it needs more room, the first measure of the line is moved right and compressed.
- In a piece that changes key, each key is transposed on its own. Key changes are set again where they stand, also at the end of a line, and make room the same way. Naturals cancel the old key when the new one has fewer sharps or flats of the same kind, or none. A key that becomes C major prints no signature; one that leaves C major gets its signature on the first line it applies to.
- Chord symbols are transposed and set with the letters the document already prints. If a letter is missing, the closest installed typeface is used. A printed key such as "Key: E" is rewritten.
- A chord row moves up when notes rise into it, and lyrics move down when notes descend into them. If the staves of a system then stand too close, they move apart into free space on the same page.
- Clefs, time signatures, rests, barlines, measure numbers and titles stay as the original drew them.

## Limits

- Scans and photos are refused. So are music fonts with another glyph layout, such as the SMuFL fonts of MuseScore and Dorico, and PDFs that draw their notes without a font.
- Tablature and percussion staves are not read.
- A page is never scaled and nothing moves to the next page. A page that is too full gives a warning.
- The original glyphs stay in the file under what covers them, so a text search in the transposed PDF still finds the old chord names.
- PDF annotations, links and form fields are not carried over.
- The output is larger than the original, one to four times in the scores tested.

## Tests

```
swift test
```

ScoreKit was developed against real sheet music, which is under copyright and not in this repository. The tests that need it look for a folder `Fixtures/private`, or the path in `SCOREKIT_FIXTURES`, and are skipped when it is absent. The other tests build their own PDFs.

## Credits

ScoreKit bundles [Bravura](https://github.com/steinbergmedia/bravura), © Steinberg Media Technologies GmbH, under the SIL Open Font License 1.1. The font and its licence are in `Sources/ScoreKit/Resources`. A host that draws music symbols itself can read both through `BundledMusicFont.bravuraURL` and `BundledMusicFont.bravuraLicenseURL`.

The example is "Amazing Grace" (words by John Newton, early American melody), a public domain hymn as engraved by [PDHymns.com](https://www.pdhymns.com).
