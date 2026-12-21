# TIFF and GIF LZW

`compression.lzw` implements the TIFF LZW variant: MSB-first codes, 9--12 bit
code widths, Clear (256), EOI (257), and the TIFF early-change width rule. The
decoder is allocation-free and uses a caller-owned `LzwWorkspace` containing a
fixed 4096-entry dictionary and decode stack. `decodeLzw` is resumable and
applies the common `Result` and `DecodeLimits` contracts.

TIFF strip/tile boundaries, expected decoded sizes, predictors, and pixel
layout remain consumer responsibilities. The decoder stops at EOI and leaves
following bytes unconsumed.

## GIF image data

`decodeGifLzw` accepts the bytes of one GIF LZW payload, with the sub-block
lengths removed. It uses an initial code size of 2–8, LSB-first packing,
width growth up to 12 bits, and Clear/EOI from the minimum code size. The
decoder accepts a full dictionary that stays in use until a later Clear.
The one-shot and streaming overloads share the existing caller-owned
`LzwWorkspace`. `GifLzwState.reset` starts a stream and validates the minimum
size. A streaming call retains only bit and dictionary state. Re-offer
unconsumed bytes if a code crosses the currently available slice. Inclusive
output and expansion limits use `DecodeLimits`.

`encodeGifLzw` uses an exclusive `GifLzwEncodeWorkspace` and emits Clear,
dictionary codes, EOI and final byte padding. The caller provides a
destination sized with `gifLzwMaximumEncodedBytes` or retries a shorter
destination from the beginning. Indices must fit the declared alphabet.
Neither operation allocates or retains caller buffers. Both compile with
`@safe pure nothrow @nogc` under DIP1000. GIF dimensions, frame timing,
palettes, sub-blocks and exact pixel counts remain container responsibilities.

The contract follows [GIF89a Appendix F](https://www.w3.org/Graphics/GIF/spec-gif89a.txt).
`bash scripts/check-gif-lzw.sh` exercises both width rules, broken input,
short buffers, split input and output and expansion bounds using DMD and
LDC. Its independent Python oracle creates LSB-first literal and dictionary streams with deferred Clear,
and decodes library output with a separate phrase-table implementation. It covers every legal starting width and dictionary
saturation.
