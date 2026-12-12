# CUBE technical reference

This document describes the CUBE files that LutKit reads and writes, how it represents a lookup table, and which responsibilities remain with the host application. For a task-oriented introduction, start with the [README](../README.md).

The parser and writer are implemented in pure Dart. They follow Adobe's Cube LUT Specification 1.0 and accept the input range directives that DaVinci Resolve writes. Consumers only need to import `package:lutkit/lutkit.dart`.

## Contents

- [File structure](#file-structure)
- [Keywords](#keywords)
- [Sample data](#sample-data)
- [One-dimensional tables](#one-dimensional-tables)
- [Input domains](#input-domains)
- [Table model and sampling](#table-model-and-sampling)
- [Writing CUBE files](#writing-cube-files)
- [Storing tables in documents](#storing-tables-in-documents)
- [Limits and errors](#limits-and-errors)
- [Asynchronous decoding](#asynchronous-decoding)
- [Unsupported data](#unsupported-data)

## File structure

A CUBE file is UTF-8 text made of keyword lines and sample lines. A byte order mark is ignored. Blank lines are skipped, and a `#` starts a comment that runs to the end of the line, unless it appears inside a quoted title.

```text
# Warm highlights
TITLE "Warm highlights"
LUT_3D_SIZE 2
DOMAIN_MIN 0 0 0
DOMAIN_MAX 1 1 1
0 0 0
1 0.9 0.8
0 1 0
1 1 0.8
0 0 1
1 0.9 1
0 1 1
1 1 1
```

Fields are separated by spaces or tabs. Keywords are case-insensitive. The specification places keywords before the samples, but LutKit also accepts them after the data: a title on the last line still names the table.

## Keywords

| Keyword | Arguments | Effect |
| --- | --- | --- |
| `TITLE` | Quoted or bare text | Names the table. An empty title uses `fallbackName`. |
| `LUT_3D_SIZE` | Integer from 2 to 64 | Declares a three-dimensional table with that many samples per axis. |
| `LUT_1D_SIZE` | Integer from 2 to 65,536 | Declares three independent channel curves with that many entries. |
| `DOMAIN_MIN` | Three numbers | Sets the lowest input of the red, green and blue channels. |
| `DOMAIN_MAX` | Three numbers | Sets the highest input of each channel. |
| `LUT_1D_INPUT_RANGE` | Two numbers | Sets the same minimum and maximum input on all three channels. |
| `LUT_3D_INPUT_RANGE` | Two numbers | Same as `LUT_1D_INPUT_RANGE`. |

A file declares exactly one size. Declaring the same size keyword twice, or both `LUT_1D_SIZE` and `LUT_3D_SIZE`, is an error. When several domain keywords appear, the last one wins for each value it sets.

Other lines starting with a word, such as vendor metadata, are skipped. See [unsupported data](#unsupported-data) for the consequences.

## Sample data

Each sample line holds exactly three finite numbers: the red, green and blue outputs. Numbers use the Dart syntax for doubles, so `1`, `0.5`, `.5` and `1e-3` are all valid. `NaN`, infinities and lines with two or four numbers are rejected with the line number.

Outputs are not clamped. Values below zero or above one, as used by scene-referred or HDR tables, are kept and returned by sampling. They are stored as 32-bit floats, which keeps about seven significant digits.

In a three-dimensional table, red changes fastest, then green, then blue. The sample at grid coordinates `(r, g, b)` is the line with index `(b * size + g) * size + r`, counting from zero. The file must contain exactly `size³` samples.

## One-dimensional tables

A `LUT_1D_SIZE` file contains `size` samples. Entry `i` gives the output of each channel for the input `i / (size - 1)` of that channel, independently of the two others.

LutKit expands these curves into a separable three-dimensional grid, so the same sampling code applies to both kinds of table. The red curve varies along the red axis, the green curve along the green axis, and the blue curve along the blue axis.

- Tables of up to 64 entries become a grid of the same size, with every entry kept exactly.
- Longer tables are resampled linearly onto a 64-point grid. Fine detail between those points is lost.

The decoded table always reports the grid size, not the original number of entries.

## Input domains

The domain maps the input range of each channel onto the grid. It defaults to zero through one. With `DOMAIN_MAX 2 2 2`, an input of 1 samples the middle of the grid.

Each channel's maximum must be greater than its minimum, and both must be finite. `LUT_1D_INPUT_RANGE` and `LUT_3D_INPUT_RANGE` apply to every channel, whichever kind of table the file declares.

## Table model and sampling

`ColorLookupTable` is immutable. It exposes the following:

- `name`;
- `size`, the number of samples per axis;
- `values`, an unmodifiable `Float32List` of `size³` RGB triples in red-fastest order;
- `domainMinimum` and `domainMaximum`;
- `effectSignature`, a hash of the samples and domains for render caches.

`sample(red, green, blue)` maps each input through its domain, clamps it to the grid and interpolates the eight surrounding samples trilinearly. An input outside the domain therefore returns the value at the nearest edge of the grid.

The table does not know which color space its samples belong to and does not handle alpha. The host converts colors into the space the table expects, then converts the result back and keeps its own alpha.

## Writing CUBE files

`CubeColorLookupCodec.encode` always writes a three-dimensional table:

```text
TITLE "Warm highlights"
LUT_3D_SIZE 2
DOMAIN_MIN 0.0 0.0 0.0
DOMAIN_MAX 1.0 1.0 1.0
0.0 0.0 0.0
...
```

- A one-dimensional source is written as its expanded grid.
- Domains are always written, even at their defaults.
- Quotes and line breaks in the title are replaced by spaces. A title longer than 65,528 characters throws `CubeColorLookupFormatException`.
- Samples are written as the shortest decimal value of their stored 32-bit float, such as `0.20000000298023224` for an input of `0.2`. Decoding the export returns exactly the same samples.
- Comments, the original layout and skipped keywords are not written.

## Storing tables in documents

`toJson` returns a map that an application can embed in its own document format:

```json
{"name": "Warm highlights", "size": 2, "values": [0.0, 0.0, 0.0, "..."]}
```

`domainMinimum` and `domainMaximum` are only present when they differ from the defaults. `ColorLookupTable.fromJson` restores a missing name as `Color Lookup` and a missing or malformed domain triplet as its default. It returns `null` when the size, the number of values, a sample or the resulting domain is invalid, so a damaged document can fall back to removing the adjustment.

## Limits and errors

| Limit | Value |
| --- | --- |
| Encoded file | 32 MiB (`CubeColorLookupCodec.maximumEncodedBytes`) |
| Line length after removing the comment | 65,536 characters |
| Three-dimensional size | 2 to 64 (`ColorLookupTable.minimumSize` and `maximumSize`) |
| One-dimensional size | 2 to 65,536 (`CubeColorLookupCodec.maximumOneDimensionalSize`) |
| Samples in a file | 64³ |

Every parsing failure throws `CubeColorLookupFormatException`, a `FormatException`. Its message names the line when one is at fault. The decoder rejects these cases:

- text that is not valid UTF-8;
- a missing, duplicated, conflicting or out-of-range size;
- malformed samples, domains or input ranges;
- a number of samples different from the declared size;
- a domain that does not increase on every channel.

## Asynchronous decoding

`CubeColorLookupCodec.decodeAsync` returns the same result as `decode`. On native platforms, files of at least 256 KiB (`isolateThresholdBytes`) are parsed in a background isolate. On the web, parsing runs on the event loop. The size limit is checked before the buffer is sent to the isolate. Keep the buffer unchanged until the future completes.

## Unsupported data

- Files that combine a one-dimensional shaper and a three-dimensional table, as some DaVinci Resolve exports do, are rejected.
- `LUT_IN_VIDEO_RANGE` and `LUT_OUT_VIDEO_RANGE` are skipped like other vendor keywords. A table that relies on them is applied to full-range values.
- Other formats, such as 3DL, CSP or ICC device links, are not read.
