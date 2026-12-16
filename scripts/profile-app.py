#!/usr/bin/env python3
"""Record idle CPU/RSS samples and optionally an Instruments trace of the packaged app.

Run after building dist/Viper.app, with no other Viper or build running.
Only the app and profiler started by this script are stopped during cleanup.
"""
import argparse
import csv
import datetime
import hashlib
import json
import math
import os
from pathlib import Path
import re
import signal
import subprocess
import time


def cpu_seconds(value):
    days = 0
    if '-' in value:
        day, value = value.split('-', 1)
        days = int(day)
    seconds = 0.0
    for part in value.split(':'):
        seconds = seconds * 60 + float(part)
    return seconds + days * 86400


def sample_process(pid):
    result = subprocess.run(['/bin/ps', '-o', 'time=,rss=', '-p', str(pid)],
                            check=True, capture_output=True, text=True)
    cpu, rss = result.stdout.split()
    return cpu_seconds(cpu), int(rss) * 1024


def stop(process):
    if process is None or process.poll() is not None:
        return
    process.terminate()
    try:
        process.wait(timeout=5)
    except subprocess.TimeoutExpired:
        process.kill()
        process.wait(timeout=5)


def interrupted(signum, _frame):
    # SIGTERM must also run the child-process cleanup in finally.
    raise SystemExit(128 + signum)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--duration', type=int, default=90, help='Total observation seconds (default: 90)')
    parser.add_argument('--settle', type=int, default=15, help='Exclude initial seconds from idle average (default: 15)')
    parser.add_argument('--interval', type=float, default=1, help='CPU/RSS sampling interval in seconds (default: 1)')
    parser.add_argument('--trace', action='store_true', help='Also attach Instruments Time Profiler')
    parser.add_argument('--capture-spikes', action='store_true', help='Capture a 3-second sample when post-settling CPU reaches 3%% of one core (at most twice)')
    parser.add_argument('--output', type=Path, help='New output directory; default: .build/profiles/<UTC timestamp>')
    args = parser.parse_args()
    if not 0 <= args.settle < args.duration <= 3600 or not math.isfinite(args.interval) or not 0.1 <= args.interval <= 10:
        parser.error('Use 0 <= settle < duration <= 3600 and 0.1 <= interval <= 10.')
    if args.duration - args.settle < args.interval:
        parser.error('The observation period after settling must be at least one sampling interval.')

    root = Path(__file__).resolve().parent.parent
    binary = root / 'dist/Viper.app/Contents/MacOS/Viper'
    if not binary.is_file() or not os.access(binary, os.X_OK):
        parser.error('Build the release app first: bash scripts/build-app.sh release')
    running = subprocess.run(['/usr/bin/pgrep', '-x', 'Viper'], capture_output=True, text=True)
    if running.returncode == 0:
        parser.error('Quit the running Viper before profiling; overlapping apps invalidate the results.')
    if running.returncode != 1:
        parser.error('Cannot check for an existing Viper process: ' + running.stderr.strip())

    started = datetime.datetime.now(datetime.timezone.utc)
    stamp = started.strftime('%Y-%m-%dT%H-%M-%S-%fZ')
    output = (args.output or root / '.build/profiles' / stamp).resolve()
    try:
        output.mkdir(parents=True, exist_ok=False)
    except FileExistsError:
        parser.error('Output already exists; choose a new directory to preserve previous recordings.')
    metadata = dict(started_at_utc=started.isoformat(), binary=str(binary), duration_seconds=args.duration,
                    settle_seconds=args.settle, sample_interval_seconds=args.interval,
                    instrumented=args.trace, capture_spikes=args.capture_spikes,
                    binary_sha256=hashlib.sha256(binary.read_bytes()).hexdigest())
    for key, command in [('macos', ['/usr/bin/sw_vers', '-productVersion']),
                         ('hardware_model', ['/usr/sbin/sysctl', '-n', 'hw.model']),
                         ('commit', ['/usr/bin/git', '-C', str(root), 'rev-parse', 'HEAD'])]:
        result = subprocess.run(command, capture_output=True, text=True, check=True)
        metadata[key] = result.stdout.strip()
    metadata['working_tree_has_changes'] = bool(subprocess.run(
        ['/usr/bin/git', '-C', str(root), 'status', '--porcelain'],
        check=True, capture_output=True, text=True).stdout)
    (output / 'metadata.json').write_text(json.dumps(metadata, indent=2) + '\n')

    app = profiler = None
    spike_samples = []
    rows = []
    previous_termination_handler = signal.signal(signal.SIGTERM, interrupted)
    try:
        with (output / 'app.log').open('w') as app_log, (output / 'profiler.log').open('w') as profiler_log:
            # Instruments records the target's environment; keep unrelated tool/account values out of it.
            environment = {key: os.environ[key] for key in ['HOME', 'USER', 'LOGNAME', 'TMPDIR', 'PATH', 'LANG', 'LC_CTYPE'] if key in os.environ}
            environment['VIPER_LAUNCH_METRICS'] = '1'
            app = subprocess.Popen([str(binary)], stdout=app_log, stderr=app_log, env=environment)
            began = time.monotonic()
            print(f'Output: {output}', flush=True)
            print(f'Observing Viper PID {app.pid}; settle {args.settle}s, duration {args.duration}s.', flush=True)
            if args.trace:
                profiler = subprocess.Popen(['/usr/bin/xcrun', 'xctrace', 'record', '--template', 'Time Profiler',
                    '--attach', str(app.pid), '--time-limit', f'{args.duration}s', '--output', str(output / 'idle.trace')],
                    stdout=profiler_log, stderr=profiler_log)
            previous = None
            next_sample = began
            next_progress = 10
            with (output / 'samples.csv').open('w', newline='') as samples:
                fields = ['elapsed_seconds', 'phase', 'cpu_seconds', 'interval_seconds', 'cpu_percent_one_core', 'rss_bytes']
                writer = csv.DictWriter(samples, fieldnames=fields)
                writer.writeheader()
                while True:
                    time.sleep(max(0, next_sample - time.monotonic()))
                    if app.poll() is not None:
                        raise RuntimeError(f'Viper exited during observation (status {app.returncode}); see app.log.')
                    cpu, rss = sample_process(app.pid)
                    elapsed = time.monotonic() - began
                    interval = elapsed - previous['elapsed_seconds'] if previous else 0
                    percent = max(0, cpu - previous['cpu_seconds']) / interval * 100 if interval else 0
                    row = dict(elapsed_seconds=round(elapsed, 4), phase='idle' if elapsed >= args.settle else 'settling',
                               cpu_seconds=cpu, interval_seconds=round(interval, 4),
                               cpu_percent_one_core=round(percent, 4), rss_bytes=rss)
                    rows.append(row)
                    writer.writerow(row)
                    samples.flush()
                    idle_interval = previous is not None and previous['phase'] == 'idle' and row['phase'] == 'idle'
                    previous = row
                    if args.capture_spikes and idle_interval and percent >= 3 and len(spike_samples) < 2:
                        if not spike_samples or spike_samples[-1].poll() is not None:
                            path = output / f'spike-{len(spike_samples) + 1}-{elapsed:.0f}s.txt'
                            spike_samples.append(subprocess.Popen(['/usr/bin/sample', str(app.pid), '3', '1', '-file', str(path)],
                                stdout=profiler_log, stderr=profiler_log))
                            print(f'Capturing elevated CPU call stacks: {path.name}', flush=True)
                    if elapsed >= next_progress:
                        print(f'{elapsed:.0f}s: interval CPU {percent:.2f}% of one core, RSS {rss / 1048576:.1f} MiB', flush=True)
                        next_progress += 10
                    if elapsed >= args.duration:
                        break
                    next_sample += args.interval
                    if next_sample < time.monotonic():
                        # Skip missed slots rather than sampling in a burst with tiny denominators.
                        next_sample = time.monotonic() + args.interval
                    next_sample = min(began + args.duration, next_sample)
            if profiler:
                metadata['trace_exit_code'] = profiler.wait(timeout=args.duration + 30)
            metadata['spike_capture_exit_codes'] = [sample.wait(timeout=10) for sample in spike_samples]

            idle = [row for row in rows if row['phase'] == 'idle']
            if len(idle) < 2:
                raise RuntimeError('Too few idle samples; reduce --interval or increase --duration.')
            window = idle[-1]['elapsed_seconds'] - idle[0]['elapsed_seconds']
            metadata.update(idle_window_seconds=round(window, 4),
                idle_cpu_percent_one_core=round((idle[-1]['cpu_seconds'] - idle[0]['cpu_seconds']) / window * 100, 4),
                idle_max_interval_cpu_percent_one_core=max(row['cpu_percent_one_core'] for row in idle[1:]),
                idle_final_rss_bytes=idle[-1]['rss_bytes'], idle_max_rss_bytes=max(row['rss_bytes'] for row in idle))
            match = re.search(r'^VIPER_LAUNCH_MS=(\d+(?:\.\d+)?)$', (output / 'app.log').read_text(), re.MULTILINE)
            metadata['launch_ms'] = float(match.group(1)) if match else None
            (output / 'summary.json').write_text(json.dumps(metadata, indent=2) + '\n')
            print(json.dumps(metadata, indent=2), flush=True)
            if profiler and metadata['trace_exit_code'] != 0:
                raise RuntimeError('Instruments recording failed; see profiler.log. CPU/RSS samples were preserved.')
            if any(code != 0 for code in metadata['spike_capture_exit_codes']):
                raise RuntimeError('A spike capture failed; see profiler.log. CPU/RSS samples were preserved.')
    finally:
        for sample in spike_samples:
            stop(sample)
        if profiler and profiler.poll() is None:
            profiler.send_signal(signal.SIGINT)
            try:
                profiler.wait(timeout=5)
            except subprocess.TimeoutExpired:
                stop(profiler)
        stop(app)
        signal.signal(signal.SIGTERM, previous_termination_handler)


if __name__ == '__main__':
    main()
