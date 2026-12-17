"""Regression tests for Pty.close. Run: python3 -m unittest discover -s scripts -p 'test_*.py'"""

import os
import signal
import time
import unittest

from restore_matrix import Pty


class Hang(Exception):
    pass


def _alarm(_signum, _frame):
    raise Hang("Pty.close hung")


class PtyCloseTest(unittest.TestCase):
    def setUp(self):
        signal.signal(signal.SIGALRM, _alarm)
        signal.alarm(10)

    def tearDown(self):
        signal.alarm(0)

    def assert_closes(self, command, **opts):
        session = Pty(command)
        time.sleep(0.3)  # let sh install its trap
        started = time.time()
        session.close(**opts)
        self.assertLess(time.time() - started, 3)
        with self.assertRaises(ChildProcessError):
            os.waitpid(session.pid, os.WNOHANG)

    def test_child_that_floods_output_on_sigterm(self):
        # More than any PTY buffer holds: a non-draining close deadlocks.
        self.assert_closes(
            'trap "head -c 1000000 /dev/zero; exit 0" TERM; while :; do sleep 1; done'
        )

    def test_child_that_ignores_sigterm_is_killed(self):
        self.assert_closes('trap "" TERM; while :; do sleep 1; done', timeout=1)


if __name__ == "__main__":
    unittest.main()
