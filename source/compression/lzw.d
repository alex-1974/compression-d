/// TIFF and GIF LZW within caller-owned buffers.
module compression.lzw;

import compression.bitstream : BitReader;
import compression.core;

enum size_t lzwDictionarySize = 4096;

struct LzwWorkspace
{
    uint[lzwDictionarySize] prefix;
    ubyte[lzwDictionarySize] suffix;
    ubyte[lzwDictionarySize] stack;
}

private enum Phase : ubyte { first, codes, emit, finished }

struct LzwState
{
    private Phase phase;
    private DecodeLimits limits;
    private ulong inputCount, outputCount;
    private ulong bitBuffer;
    private uint bitCount;
    private uint nextCode;
    private uint clearCode = 256;
    private uint initialWidth = 9;
    private bool gif;
    private BitReader gifBits;
    private uint codeWidth;
    private uint previous;
    private ubyte firstByte;
    private bool havePrevious;
    private size_t stackLength, stackIndex;

    @safe pure nothrow @nogc:

    @property ulong totalInput() const { return inputCount; }
    @property ulong totalOutput() const { return outputCount; }

    void reset(DecodeLimits newLimits = DecodeLimits.init)
    {
        this = LzwState.init;
        limits = newLimits;
        phase = Phase.first;
        nextCode = 258;
        codeWidth = 9;
    }
}

/// Resumable GIF LZW state. Reset before each image data stream.
struct GifLzwState
{
    private LzwState core;

    @safe pure nothrow @nogc:

    @property ulong totalInput() const { return core.totalInput; }
    @property ulong totalOutput() const { return core.totalOutput; }

    /// GIF's minimum code size is in 2..8. An invalid size disables decoding.
    bool reset(uint minimumCodeSize, DecodeLimits limits = DecodeLimits.init)
    {
        core.reset(limits);
        if (minimumCodeSize < 2 || minimumCodeSize > 8)
            return false;
        core.gif = true;
        core.clearCode = 1U << minimumCodeSize;
        core.nextCode = core.clearCode + 2;
        core.initialWidth = core.codeWidth = minimumCodeSize + 1;
        return true;
    }
}

private Result readCode(ref LzwState state, scope const(ubyte)[] input,
    ref size_t consumed, bool endOfInput)
    @safe pure nothrow @nogc
{
    if (state.gif)
    {
        const before = consumed;
        const code = state.gifBits.read(input, consumed, state.codeWidth, endOfInput);
        if (code.status != DecodeStatus.done)
            return code.status == DecodeStatus.needInput ? Result.needInput
                : Result.failure(code.error, 0, 0, state.inputCount);
        const error = advanceInput(state.inputCount, consumed - before);
        return error == ErrorCode.none ? Result.done(code.value)
            : Result.failure(error, 0, 0, state.inputCount);
    }

    while (state.bitCount < state.codeWidth)
    {
        if (consumed == input.length)
        {
            if (endOfInput)
                return Result.failure(ErrorCode.truncatedInput, consumed, 0,
                    state.inputCount);
            return Result.needInput(consumed, 0);
        }
        state.bitBuffer = (state.bitBuffer << 8) | input[consumed++];
        state.bitCount += 8;
        ++state.inputCount;
    }
    state.bitCount -= state.codeWidth;
    const ulong mask = (1UL << state.codeWidth) - 1;
    const uint code = cast(uint)((state.bitBuffer >> state.bitCount) & mask);
    if (state.bitCount == 0) state.bitBuffer = 0;
    else state.bitBuffer &= (1UL << state.bitCount) - 1;
    return Result.done(code, 0);
}

Result decodeLzw(ref LzwState state, ref LzwWorkspace workspace,
    scope const(ubyte)[] input, scope ubyte[] output, bool endOfInput = false)
    @safe pure nothrow @nogc
{
    size_t consumed, produced;
    if (state.phase == Phase.finished)
        return Result.failure(ErrorCode.invalidArgument);

    while (true)
    {
        if (state.phase == Phase.emit)
        {
            while (state.stackIndex != 0)
            {
                if (produced == output.length)
                    return Result.needOutput(consumed, produced);
                const error = state.limits.checkGrowth(state.inputCount,
                    state.outputCount, 1);
                if (error != ErrorCode.none)
                    return Result.failure(error, consumed, produced, state.inputCount);
                output[produced++] = workspace.stack[--state.stackIndex];
                ++state.outputCount;
            }
            state.phase = Phase.codes;
            continue;
        }
        auto read = readCode(state, input, consumed, endOfInput);
        if (read.status != DecodeStatus.done)
            return Result(read.status, consumed, produced, read.error);
        const uint code = cast(uint) read.consumed;
        if (code == state.clearCode)
        {
            state.nextCode = state.clearCode + 2;
            state.codeWidth = state.initialWidth;
            state.havePrevious = false;
            state.phase = Phase.first;
            continue;
        }
        if (code == state.clearCode + 1)
        {
            state.phase = Phase.finished;
            return Result.done(consumed, produced);
        }
        if (code >= lzwDictionarySize || (state.phase == Phase.first && code >= state.clearCode))
            return Result.failure(ErrorCode.invalidData, consumed, produced, state.inputCount);

        if (state.phase == Phase.first)
        {
            state.firstByte = cast(ubyte) code;
            workspace.stack[0] = state.firstByte;
            state.stackLength = 1; state.stackIndex = 1;
            state.previous = code; state.havePrevious = true;
            state.phase = Phase.emit;
            continue;
        }

        uint cursor = code;
        if (code == state.nextCode)
        {
            if (!state.havePrevious || state.stackLength >= lzwDictionarySize)
                return Result.failure(ErrorCode.invalidData, consumed, produced, state.inputCount);
            workspace.stack[0] = state.firstByte;
            state.stackLength = 1;
            cursor = state.previous;
        }
        else if (code < state.nextCode)
        {
            state.stackLength = 0;
        }
        else
            return Result.failure(ErrorCode.invalidData, consumed, produced, state.inputCount);

        while (cursor >= state.clearCode)
        {
            if (state.stackLength >= lzwDictionarySize || cursor >= state.nextCode)
                return Result.failure(ErrorCode.invalidData, consumed, produced, state.inputCount);
            workspace.stack[state.stackLength++] = workspace.suffix[cursor];
            cursor = workspace.prefix[cursor];
        }
        if (state.stackLength >= lzwDictionarySize)
            return Result.failure(ErrorCode.invalidData, consumed, produced, state.inputCount);
        // The root literal is the first byte of this phrase. The suffix of
        // a dictionary code is its last byte, which can differ.
        const currentFirst = cast(ubyte) cursor;
        workspace.stack[state.stackLength++] = currentFirst;
        state.firstByte = currentFirst;

        if (state.havePrevious && state.nextCode < lzwDictionarySize)
        {
            workspace.prefix[state.nextCode] = state.previous;
            workspace.suffix[state.nextCode] = currentFirst;
            ++state.nextCode;
            if (state.codeWidth < 12
                && state.nextCode == (1U << state.codeWidth) - (state.gif ? 0 : 1))
                ++state.codeWidth;
        }
        state.previous = code;
        state.havePrevious = true;
            state.stackIndex = state.stackLength;
        state.phase = Phase.emit;
    }
}

Result decodeLzw(scope const(ubyte)[] input, scope ubyte[] output,
    ref LzwWorkspace workspace, DecodeLimits limits = DecodeLimits.init)
    @safe pure nothrow @nogc
{
    LzwState state;
    state.reset(limits);
    return decodeLzw(state, workspace, input, output, true);
}


/** Decode LSB-first GIF codes from contiguous payload bytes. The container
    owns sub-block lengths and the expected decoded pixel count.
 */
Result decodeGifLzw(ref GifLzwState state, ref LzwWorkspace workspace,
    scope const(ubyte)[] input, scope ubyte[] output, bool endOfInput = false)
@safe pure nothrow @nogc
{
    if (!state.core.gif)
        return Result.failure(ErrorCode.invalidArgument);
    return decodeLzw(state.core, workspace, input, output, endOfInput);
}

/// One-shot GIF LZW decode. Bytes following EOI are left unconsumed.
Result decodeGifLzw(scope const(ubyte)[] input, scope ubyte[] output, uint minimumCodeSize,
    ref LzwWorkspace workspace, DecodeLimits limits = DecodeLimits.init)
@safe pure nothrow @nogc
{
    GifLzwState state;
    if (!state.reset(minimumCodeSize, limits))
        return Result.failure(ErrorCode.invalidArgument);
    return decodeGifLzw(state, workspace, input, output, true);
}

private enum gifTableSize = 8192;

/// Bounded dictionary owned exclusively by the caller during encoding.
struct GifLzwEncodeWorkspace
{
    // An entry consists of a 20-bit key (12-bit prefix and 8-bit symbol)
    // followed by a 12-bit code. Zero means the slot is unused.
    private uint[gifTableSize] entries;

    private size_t slot(uint key) const @safe pure nothrow @nogc
    {
        size_t index = (key * 2_654_435_761U) >> 19;
        while (entries[index] != 0 && (entries[index] >> 12) != key)
            index = (index + 1) & (gifTableSize - 1);
        return index;
    }
}

/// Safe upper bound for a one-shot GIF LZW encode, with size_t.max on overflow.
size_t gifLzwMaximumEncodedBytes(size_t samples) @safe pure nothrow @nogc
{
    return samples > (size_t.max - 4) / 2 ? size_t.max : samples * 2 + 4;
}

private struct GifCodeWriter
{
    uint clearCode, initialWidth, width, pending, bits, next;
    size_t produced;
    bool previous;

    bool put(uint code, scope ubyte[] output) @safe pure nothrow @nogc
    {
        if ((bits + width) / 8 > output.length - produced)
            return false;
        pending |= code << bits;
        bits += width;
        while (bits >= 8)
        {
            output[produced++] = cast(ubyte)pending;
            pending >>= 8;
            bits -= 8;
        }

        // Code widths follow what the decoder has seen. The encoder's
        // dictionary is one insertion ahead between ordinary codes.
        if (code == clearCode)
        {
            width = initialWidth;
            next = clearCode + 2;
            previous = false;
        }
        else if (code != clearCode + 1)
        {
            if (previous && next < lzwDictionarySize)
            {
                ++next;
                if (width < 12 && next == (1U << width))
                    ++width;
            }
            previous = true;
        }
        return true;
    }

    bool finish(scope ubyte[] output) @safe pure nothrow @nogc
    {
        if (bits == 0)
            return true;
        if (produced == output.length)
            return false;
        output[produced++] = cast(ubyte)pending;
        return true;
    }
}

/** Encode one GIF LZW payload, emitting an initial clear, dictionary resets
    when needed, and EOI. Indices must fit minimumCodeSize (2..8).
    There is no container framing. A short buffer returns needOutput and
    may contain a prefix. Retry the one-shot operation with more space.
 */
Result encodeGifLzw(scope const(ubyte)[] input, scope ubyte[] output,
    uint minimumCodeSize, ref GifLzwEncodeWorkspace workspace)
@safe pure nothrow @nogc
{
    if (minimumCodeSize < 2 || minimumCodeSize > 8)
        return Result.failure(ErrorCode.invalidArgument);
    const clear = 1U << minimumCodeSize;
    if (minimumCodeSize != 8)
        foreach (index, symbol; input)
            if (symbol >= clear)
                return Result.failure(ErrorCode.invalidData, index);

    const width = minimumCodeSize + 1;
    auto writer = GifCodeWriter(clear, width, width);
    if (!writer.put(clear, output))
        return Result.needOutput;

    if (input.length != 0)
    {
        workspace.entries[] = 0;
        uint next = clear + 2;
        uint prefix = input[0];
        foreach (size_t i; 1 .. input.length)
        {
            const symbol = input[i];
            const key = (prefix << 8) | symbol;
            const slot = workspace.slot(key);
            const entry = workspace.entries[slot];
            if (entry != 0)
            {
                prefix = entry & 4095;
                continue;
            }

            if (!writer.put(prefix, output))
                return Result.needOutput(i, writer.produced);
            if (next < lzwDictionarySize)
                workspace.entries[slot] = (key << 12) | next++;
            else
            {
                if (!writer.put(clear, output))
                    return Result.needOutput(i, writer.produced);
                workspace.entries[] = 0;
                next = clear + 2;
            }
            prefix = symbol;
        }
        if (!writer.put(prefix, output))
            return Result.needOutput(input.length, writer.produced);
    }

    if (!writer.put(clear + 1, output) || !writer.finish(output))
        return Result.needOutput(input.length, writer.produced);
    return Result.done(input.length, writer.produced);
}
