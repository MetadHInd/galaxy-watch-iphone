#!/usr/bin/env python3
"""Battery use of the watch in % per hour, from what the watch itself records. Read only.

Usage: scripts/watch-battery.py IP:PORT      (or a file with the output of `dumpsys batterystats`)
"""
import os
import re
import subprocess
import sys

UNITS = {'d': 86400, 'h': 3600, 'm': 60, 's': 1, 'ms': .001}


def seconds(text):
    return sum(int(n) * UNITS[u] for n, u in re.findall(r'(\d+)(ms|[dhms])', text))


def discharges(text):
    """One run for each unbroken drop: [(level, seconds, screen off)], oldest first."""
    days, reading, day = [], False, None
    for line in text.split('\n'):
        if 'Statistics since last charge' in line: break
        if m := re.search(r'Daily from (\S+) to (\S+):', line): day = f'{m[1]} to {m[2]}'
        if m := re.search(r'Current start time: (\S+)', line): day = f'since {m[1]}'
        if 'ischarge step durations' in line: reading = True; days.append((day, []))
        elif 'harge step durations' in line: reading = False
        elif reading and (m := re.match(r'\s+#\d+: \+(\S+) to (\d+) \((.*)\)', line)):
            days[-1][1].append((int(m[2]), seconds(m[1]), 'screen-off' in m[3]))
    out = []
    for day, steps in days:
        runs = []
        for step in reversed(steps):
            if runs and step[0] == runs[-1][-1][0] - 1: runs[-1].append(step)
            else: runs.append([step])
        out.append((day, runs))
    return out


def rate(steps): return 3600 * len(steps) / max(sum(s[1] for s in steps), .001)


def main():
    if len(sys.argv) != 2: sys.exit(__doc__)
    if os.path.exists(sys.argv[1]): text = open(sys.argv[1], errors='replace').read()
    else:
        adb = os.path.join(os.environ.get('ANDROID_HOME', os.path.expanduser('~/Library/Android/sdk')), 'platform-tools/adb')
        text = subprocess.run([adb, '-s', sys.argv[1], 'shell', 'dumpsys', 'batterystats'], capture_output=True, text=True, errors='replace', check=True).stdout
    for day, runs in discharges(text):
        print(day)
        for run in runs:
            if len(run) < 5: continue  # too short to work out a rate
            off = [s for s in run if s[2]]
            print(f'  from {run[0][0] + 1}% to {run[-1][0]}% in {sum(s[1] for s in run) / 3600:.1f} h: {rate(run):.1f}% per hour'
                  + (f'; with the screen off {rate(off):.1f} ({len(off)} steps)' if off else ''))


if __name__ == '__main__': main()
