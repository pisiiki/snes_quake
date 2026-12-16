"""Display serialized progress while running the published build entry point."""

import builtins
from pathlib import Path
import runpy
import sys
from threading import Event, Lock, Thread


class BuildConsole:
    def __init__(self, interval=10):
        self.interval = interval
        self.original_print = builtins.print
        self.lock = Lock()
        self.finished = Event()
        self.thread = None
        self.dots_open = False

    def print_message(self, *values, **options):
        stream = options.get("file")
        if stream is not None and stream not in (sys.stdout, sys.stderr):
            self.original_print(*values, **options)
            return
        with self.lock:
            self._finish_dot_line()
            self.original_print(*values, **options)
            if self.thread is None and values and isinstance(values[0], str):
                message = values[0]
                if message.startswith("Building playable ") and message.endswith(" source assets"):
                    self.thread = Thread(target=self._heartbeat, name="build-progress", daemon=True)
                    self.thread.start()

    def _heartbeat(self):
        while not self.finished.wait(self.interval):
            with self.lock:
                self.original_print(".", end="", flush=True)
                self.dots_open = True

    def _finish_dot_line(self):
        if self.dots_open:
            self.original_print(flush=True)
            self.dots_open = False

    def close(self):
        self.finished.set()
        if self.thread is not None:
            self.thread.join()
        with self.lock:
            self._finish_dot_line()


def main():
    console = BuildConsole()
    builtins.print = console.print_message
    try:
        runpy.run_path(str(Path(__file__).with_name("build.py")), run_name="__main__")
    finally:
        builtins.print = console.original_print
        console.close()


if __name__ == "__main__":
    main()
