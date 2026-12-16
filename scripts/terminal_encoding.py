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
    if interactive:
        check_iex(term)
    else:
        check_elixir(term)


def check_elixir(term):
    session = Pty(f"exec elixir -pa {EBIN} scripts/terminal_encoding.exs", term=term)
    try:
        frame = expect(session, "┘".encode())
        plain = re.sub(rb"\x1b\[[0-9;?]*[A-Za-z]", b"", frame)
        for part in (ENTER_ALT, "┌──".encode(), "│Count: 0".encode(), "──┘".encode()):
            if part not in (frame if part == ENTER_ALT else plain):
                raise AssertionError(f"Missing {part!r} in {frame[:600]!r}")

        # Bare keys, no Enter: raw mode must deliver each key on its own.
        for key, digit in [(b"j", b"1"), (b"k", b"0")]:
            session.write(key)
            expect(session, b"\x1b[2;9H\x1b[32m" + digit)
        session.write(b"q")
        tail = expect(session, b"TERRA_ENCODING_RESTORED")
        if LEAVE_ALT not in tail:
            raise AssertionError("Counter did not leave the alternate screen")
    finally:
        session.close()


def check_iex(term):
    # IEx owns the terminal, so raw mode is impossible: Terra must refuse
    # cleanly instead of running line-buffered (issue #10).
    session = Pty(f"exec iex -pa {EBIN}", term=term)
    try:
        expect(session, b"iex(1)>")
        session.write(
            b'Code.require_file("examples/counter_app.exs"); Terra.run(Counter)\r'
        )
        output = expect(session, b"iex(2)>")
        if b":shell_running" not in output:
            raise AssertionError(f"Expected :shell_running in {output[-600:]!r}")
        if ENTER_ALT in output:
            raise AssertionError("Terra took over the screen inside IEx")
    finally:
        session.close()


if __name__ == "__main__":
    for term in TERMS:
        for interactive in (False, True):
            check(term, interactive)
