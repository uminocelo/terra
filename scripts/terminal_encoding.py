"""Run after mix test with python3 scripts/terminal_encoding.py."""

import re

from restore_matrix import ENTER_ALT, LEAVE_ALT, Pty

TERMS = ("xterm-256color", "xterm", "screen-256color", "tmux-256color", "linux")
EBIN = "_build/test/lib/terra/ebin"


def expect(session, token):
    output = session.read_until(token, 15)
    if token not in output:
        raise AssertionError(f"Missing {token!r} in {output[:600]!r}")
    return output


def check(term, interactive):
    shell = "iex" if interactive else "elixir"
    print(f"{term} / {shell}", flush=True)
    command = f"exec {shell} -pa {EBIN}"
    if not interactive:
        command += " scripts/terminal_encoding.exs"
    session = Pty(command, term=term)
    try:
        if interactive:
            expect(session, b"iex(1)>")
            session.write(b'Code.require_file("scripts/terminal_encoding.exs")\r')

        frame = expect(session, "┘".encode())
        plain = re.sub(rb"\x1b\[[0-9;?]*[A-Za-z]", b"", frame)
        for part in (ENTER_ALT, "┌──".encode(), "│Count: 0".encode(), "──┘".encode()):
            if part not in (frame if part == ENTER_ALT else plain):
                raise AssertionError(f"Missing {part!r} in {frame[:600]!r}")

        # IEx may buffer a whole line. Wait for each redraw before the next key.
        for key, digit in [(b"j", b"1"), (b"k", b"0")]:
            session.write(key + (b"\r" if interactive else b""))
            expect(session, b"\x1b[2;9H\x1b[32m" + digit)
        session.write(b"q\r" if interactive else b"q")
        tail = expect(session, b"TERRA_ENCODING_RESTORED")
        if LEAVE_ALT not in tail:
            raise AssertionError("Counter did not leave the alternate screen")
    finally:
        session.close()


if __name__ == "__main__":
    for term in TERMS:
        for interactive in (False, True):
            check(term, interactive)
