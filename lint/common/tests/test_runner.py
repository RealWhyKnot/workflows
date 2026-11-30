from __future__ import annotations

import contextlib
import io
import unittest

from lint.common.tests.runner import run_tests


class RunnerTests(unittest.TestCase):
    def test_no_tests_fails_with_a_message(self) -> None:
        output = io.StringIO()
        errors = io.StringIO()
        with contextlib.redirect_stdout(output), contextlib.redirect_stderr(errors):
            code = run_tests([])
        self.assertEqual(code, 1)
        self.assertIn("No tests found", errors.getvalue())
        self.assertNotIn("OK", output.getvalue())


if __name__ == "__main__":
    _ = unittest.main()
