"""Run a command on a simulated 80x24 terminal.

usage: terminal.py [--interrupt TEXT | --answer TEXT] COMMAND...

Prints the largest number of lines the display redrew, then the final screen,
and exits with the command's status, or 124 after 30 seconds or $TERMINAL_TIMEOUT. --interrupt
presses Ctrl-C once TEXT has appeared, and prints the screen at that moment
between "--- interrupted at" and "--- end". --answer types $TERMINAL_ANSWER and
Enter each time TEXT appears, and prints how often it did.
"""
import fcntl
import os
import pty
import re
import select
import signal
import struct
import sys
import termios
import time


def replay(text):
    """Return the screen the text leaves, and the most lines it redrew."""
    rows, x, y, tallest = [""], 0, 0, 0
    for match in re.finditer(r"\x1b\[([?0-9;]*)([A-Za-z])|([\s\S])", text):
        number, code, char = match.groups()
        if code == "A":
            tallest = max(tallest, int(number or 1))
            y = max(0, y - int(number or 1))
        elif code in ("K", "J"):
            rows[y] = rows[y][:x]
            if code == "J":
                del rows[y + 1:]
        elif char == "\r":
            x = 0
        elif char == "\n":
            x, y = 0, y + 1
            if y == len(rows):
                rows.append("")
        elif char:
            rows[y] = rows[y].ljust(x)[:x] + char + rows[y][x + 1:]
            x += 1
    return "\n".join(rows), tallest


args = sys.argv[1:]
interrupt = question = None
answered = 0
if args[0] == "--answer":
    question, args = args[1].encode(), args[2:]
if args[0] == "--interrupt":
    interrupt, args = args[1].encode(), args[2:]

pid, fd = pty.fork()
if pid == 0:
    # a shell started in the background ignores Ctrl-C; undo that here
    signal.signal(signal.SIGINT, signal.SIG_DFL)
    fcntl.ioctl(0, termios.TIOCSWINSZ, struct.pack("HHHH", 24, 80, 0, 0))
    os.environ["TERM"] = "xterm-256color"
    os.execvp(args[0], args)

deadline = time.time() + int(os.environ.get("TERMINAL_TIMEOUT", "30"))
output = b""
while time.time() < deadline:
    if select.select([fd], [], [], 0.1)[0]:
        try:
            data = os.read(fd, 65536)
        except OSError:
            break
        if not data:
            break
        output += data
    if interrupt and interrupt in output:
        screen = replay(output.decode("utf-8", "replace"))[0]
        print(f"--- interrupted at\n{screen}\n--- end")
        os.write(fd, b"\x03")
        interrupt = None
    if question and output.count(question) > answered:
        # sudo discards what is typed before it has turned echo off
        time.sleep(0.5)
        os.write(fd, os.environ["TERMINAL_ANSWER"].encode() + b"\n")
        answered += 1
else:
    os.kill(pid, signal.SIGKILL)
    print("timed out")
status = os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1])

text = output.decode("utf-8", "replace")
screen, tallest = replay(text)
if question:
    print(f"answered: {answered}")
print(f"window: {tallest} lines")
print("cursor: " + ("shown" if text.rfind("\x1b[?25h") > text.rfind("\x1b[?25l") else "hidden"))
print(screen)
sys.exit(124 if status == -9 else status)
