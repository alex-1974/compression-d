module gif_lzw_tests;

import compression.core : DecodeLimits, DecodeStatus, ErrorCode;
import compression.lzw : GifLzwState, GifLzwEncodeWorkspace, LzwWorkspace,
    decodeGifLzw, encodeGifLzw, gifLzwMaximumEncodedBytes;

@safe pure nothrow @nogc unittest
{
    // Clear, literal 1, code next (1,1), and EOI, packed at width 3.
    immutable ubyte[2] stream = [0x8c, 0x0b];
    ubyte[4] samples;
    LzwWorkspace workspace;
    auto decoded = decodeGifLzw(stream[], samples[], 2, workspace);
    assert(decoded.status == DecodeStatus.done && decoded.consumed == 2 && decoded.produced == 3);
    assert(samples[0] == 1 && samples[1] == 1 && samples[2] == 1);

    assert(decodeGifLzw(stream[0 .. 1], samples[], 2, workspace).error.code
        == ErrorCode.truncatedInput);
    assert(decodeGifLzw(stream[], samples[], 2, workspace, DecodeLimits(2)).error.code
        == ErrorCode.outputLimitExceeded);
    assert(decodeGifLzw(stream[], samples[], 2, workspace, DecodeLimits(10, 1)).error.code
        == ErrorCode.expansionLimitExceeded);
    assert(decodeGifLzw(stream[], samples[0 .. 2], 2, workspace).status == DecodeStatus.needOutput);
    assert(decodeGifLzw(stream[], samples[], 1, workspace).error.code == ErrorCode.invalidArgument);

    GifLzwState state;
    assert(!state.reset(9));
    assert(decodeGifLzw(state, workspace, stream[], samples[]).error.code == ErrorCode.invalidArgument);
    assert(state.reset(2));
    immutable ubyte[3] framed = [0x8c, 0x0b, 0xff];
    decoded = decodeGifLzw(state, workspace, framed[], samples[]);
    assert(decoded.status == DecodeStatus.done && state.totalInput == 2 && state.totalOutput == 3);
}

@safe pure nothrow @nogc unittest
{
    GifLzwEncodeWorkspace workspace;
    ubyte[4] output;
    immutable ubyte[3] indices = [1, 1, 1];
    const encoded = encodeGifLzw(indices[], output[], 2, workspace);
    assert(encoded.status == DecodeStatus.done && encoded.consumed == 3 && encoded.produced == 2);
    assert(output[0 .. 2] == [0x8c, 0x0b]);
    assert(encodeGifLzw(indices[], output[0 .. 1], 2, workspace).status == DecodeStatus.needOutput);
    immutable ubyte[1] invalid = [4];
    assert(encodeGifLzw(invalid[], output[], 2, workspace).error.code == ErrorCode.invalidData);
    assert(encodeGifLzw(indices[], output[], 9, workspace).error.code == ErrorCode.invalidArgument);
    assert(gifLzwMaximumEncodedBytes(size_t.max) == size_t.max);
}
