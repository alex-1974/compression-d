module gif_lzw_oracle;

import compression.core : DecodeLimits, DecodeStatus;
import compression.lzw : GifLzwEncodeWorkspace, GifLzwState, LzwWorkspace,
    decodeGifLzw, encodeGifLzw, gifLzwMaximumEncodedBytes;
import std.conv : to;
import std.file : read, write;

void main(string[] args)
{
    assert(args.length == 6);
    const minimum = args[2].to!uint;
    const input = cast(ubyte[])read(args[3]);
    const length = args[5].to!size_t;
    if (args[1] == "encode")
    {
        GifLzwEncodeWorkspace workspace;
        auto buffer = new ubyte[gifLzwMaximumEncodedBytes(input.length)];
        const result = encodeGifLzw(input, buffer, minimum, workspace);
        assert(result.status == DecodeStatus.done && result.consumed == input.length);
        write(args[4], buffer[0 .. result.produced]);
        return;
    }

    assert(args[1] == "decode");
    LzwWorkspace workspace;
    auto samples = new ubyte[length];
    const decoded = decodeGifLzw(input, samples, minimum, workspace, DecodeLimits(length));
    assert(decoded.status == DecodeStatus.done && decoded.produced == length
        && decoded.consumed == input.length);

    // Re-offer unread input when a code crosses the current visible boundary.
    GifLzwState state;
    assert(state.reset(minimum, DecodeLimits(length)));
    auto split = new ubyte[length];
    size_t inputOffset, outputOffset;
    size_t visible = input.length == 0 ? 0 : 1;
    while (true)
    {
        const limit = outputOffset + (length - outputOffset < 5 ? length - outputOffset : 5);
        const step = decodeGifLzw(state, workspace, input[inputOffset .. visible],
            split[outputOffset .. limit], visible == input.length);
        inputOffset += step.consumed;
        outputOffset += step.produced;
        if (step.status == DecodeStatus.done)
            break;
        assert(step.status == DecodeStatus.needInput || step.status == DecodeStatus.needOutput);
        if (step.status == DecodeStatus.needInput)
        {
            assert(visible < input.length);
            ++visible;
        }
        else
            assert(outputOffset < length);
    }
    assert(state.totalOutput == length && state.totalInput == input.length);
    assert(inputOffset == input.length && outputOffset == length && split == samples);
    write(args[4], samples);
}
