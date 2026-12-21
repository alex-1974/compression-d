#!/usr/bin/env python3
"""Independent GIF LZW packet and sample checks."""

from pathlib import Path
import random
import subprocess
import sys
import tempfile


def pack_codes(codes, minimum):
    """Track the code table size as a consumer sees each code."""
    clear = 1 << minimum
    packed = bytearray((len(codes) * 12 + 7) // 8)
    position = 0
    size = clear + 2
    previous = False
    for code in codes:
        width = min(12, max(minimum + 1, size.bit_length()))
        for bit in range(width):
            packed[position // 8] |= ((code >> bit) & 1) << (position % 8)
            position += 1
        if code == clear:
            size = clear + 2
            previous = False
        elif code != clear + 1:
            if previous and size < 4096:
                size += 1
            previous = True
    return bytes(packed[:(position + 7) // 8])


def dictionary_stream(data, minimum):
    """Emit reference dictionary phrases, freezing the table when it fills."""
    clear = 1 << minimum
    table = {bytes([value]): value for value in range(clear)}
    phrase = b""
    codes = [clear]
    for value in data:
        symbol = bytes([value])
        longer = phrase + symbol
        if longer in table:
            phrase = longer
            continue
        codes.append(table[phrase])
        code = len(table) + 2
        if code < 4096:
            table[longer] = code
        phrase = symbol
    if phrase:
        codes.append(table[phrase])
    codes.append(clear + 1)
    return pack_codes(codes, minimum)


def unpack(encoded, minimum):
    """Decode by storing whole phrases and indexing into the bit array."""
    clear = 1 << minimum
    base = [bytes([index]) for index in range(clear)] + [None, None]
    table = base.copy()
    previous = None
    samples = bytearray()
    position = 0
    widths = set()
    resets = 0
    while True:
        width = min(12, max(minimum + 1, len(table).bit_length()))
        # The next free code, not the greatest occupied code, determines width.
        assert position + width <= len(encoded) * 8
        code = sum((encoded[(position + bit) // 8] >> ((position + bit) % 8) & 1) << bit
                   for bit in range(width))
        position += width
        widths.add(width)
        if code == clear:
            resets += 1
            table = base.copy()
            previous = None
            continue
        if code == clear + 1:
            assert (position + 7) // 8 == len(encoded)
            return bytes(samples), widths, resets
        if code == len(table):
            assert previous is not None
            phrase = previous + previous[:1]
        else:
            assert code < len(table)
            phrase = table[code]
        if previous is not None and len(table) < 4096:
            table.append(previous + phrase[:1])
        samples.extend(phrase)
        previous = phrase


def check(binary, folder):
    rng = random.Random(57039)
    input_file = folder / "input"
    output_file = folder / "output"
    cases = 0
    for minimum in range(2, 9):
        alphabet = 1 << minimum
        high_entropy = bytes(rng.randrange(alphabet) for _ in range(48000))
        for data in (b"", bytes([1, 1, 1]), bytes([0, 1, 0, 1, 0, 1, 0]),
                     bytes(i % alphabet for i in range(3200)), high_entropy):
            for reference in (pack_codes([alphabet, *data, alphabet + 1], minimum),
                              dictionary_stream(data, minimum)):
                assert unpack(reference, minimum)[0] == data
                input_file.write_bytes(reference)
                subprocess.run([binary, "decode", str(minimum), input_file, output_file,
                                str(len(data))], check=True)
                assert output_file.read_bytes() == data

            input_file.write_bytes(data)
            subprocess.run([binary, "encode", str(minimum), input_file, output_file, str(len(data))], check=True)
            actual, widths, resets = unpack(output_file.read_bytes(), minimum)
            assert actual == data
            if data is high_entropy:
                assert widths == set(range(minimum + 1, 13)) and resets > 1
            cases += 1
    print(f"GIF LZW differential verified {cases * 2} reference decodes and {cases} encodes")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="compression-gif-") as directory:
        check(Path(sys.argv[1]).resolve(), Path(directory))
