# Using LutKit

## Data layout

A table contains `size * size * size` consecutive RGB triples, with red changing fastest, then green and blue. The input range defaults to zero through one per channel. Sampling maps the input through its domain and clamps the resulting coordinates to the grid. The host chooses the color space and manages alpha.

Export writes the resolved 3D table. A 1D file expands to a separable grid. Original comments, formatting and ignored vendor directives are not retained. Use `toJson` and `ColorLookupTable.fromJson` to store the resolved table in an application document.

## Import limits

Supply a single `LUT_3D_SIZE` between 2 and 64, or a `LUT_1D_SIZE` between 2 and 65,536, and exactly the corresponding number of triples. A 1D table longer than 64 entries is resampled linearly onto a 64-point grid. `LUT_1D_INPUT_RANGE` and `LUT_3D_INPUT_RANGE` set the same domain on all three channels, like `DOMAIN_MIN` and `DOMAIN_MAX`. The decoder accepts at most 32 MiB. It rejects invalid domain ranges, non-finite samples and unsupported combinations of sizes. Use `fallbackName` for files without a title.

For large files, await `CubeColorLookupCodec.decodeAsync`. On native Dart it moves decoding to an isolate from 256 KiB. On the web the work runs on the event loop. Keep the input buffer unchanged until the future completes.
