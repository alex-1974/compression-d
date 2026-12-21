#!/usr/bin/env python3
"""Independent GIF LZW packet and sample checks."""

from pathlib import Path
import random
import subprocess
import sys
import tempfile


def fixed_literal_stream(data, minimum):
    """Emit legal literal codes, keeping the table full until EOI."""
    clear = 1 << minimum
    codes = [clear, *data, clear + 1]
    position = 0
    next_code = clear + 2
    width = minimum + 1
    packed = bytearray((len(codes) * 12 + 7) // 8)
    for index, code in enumerate(codes):
        for bit in range(width):
            packed[position // 8] |= ((code >> bit) & 1) << (position % 8)
            position += 1
        if index >= 2 and next_code < 4096:
            next_code += 1
            if next_code == 1 << width and width < 12:
                width += 1
    return bytes(packed[:(position + 7) // 8])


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
        for data in (b"", bytes([1, 1, 1]), bytes(i % alphabet for i in range(3200)), high_entropy):
            reference = fixed_literal_stream(data, minimum)
            assert unpack(reference, minimum)[0] == data
            input_file.write_bytes(reference)
            subprocess.run([binary, "decode", str(minimum), input_file, output_file, str(len(data))], check=True)
            assert output_file.read_bytes() == data

            input_file.write_bytes(data)
            subprocess.run([binary, "encode", str(minimum), input_file, output_file, str(len(data))], check=True)
            actual, widths, resets = unpack(output_file.read_bytes(), minimum)
            assert actual == data
            if data is high_entropy:
                assert widths == set(range(minimum + 1, 13)) and resets > 1
            cases += 1
    print(f"GIF LZW differential verified {cases} cases in both directions")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="compression-gif-") as directory:
        check(Path(sys.argv[1]).resolve(), Path(directory))
