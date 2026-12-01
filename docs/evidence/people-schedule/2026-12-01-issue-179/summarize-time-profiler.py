#!/usr/bin/env python3
"""Project local xctrace XML into the shareable #179 Time Profiler summary."""

import argparse
from collections import Counter
from datetime import datetime
import json
from pathlib import Path
import xml.etree.ElementTree as ET
from zoneinfo import ZoneInfo


def table(path, schema):
    nodes = ET.parse(path).getroot().findall('node')
    if len(nodes) != 1 or nodes[0].find('schema').get('name') != schema:
        raise ValueError(f'Expected one {schema} table')
    node = nodes[0]
    by_id = {el.get('id'): el for el in node.iter() if el.get('id')}

    def read(row, field):
        value = row.find(field)
        return by_id[value.get('ref')] if value.get('ref') else value

    return node.findall('row'), read


def summarize(args):
    runs = ET.parse(args.toc).getroot().findall('run')
    if len(runs) != 1 or runs[0].findtext('info/summary/template-name') != 'Time Profiler':
        raise ValueError('Expected one Time Profiler run')
    run = runs[0]
    summary = run.find('info/summary')
    device = run.find('info/target/device')
    version = summary.findtext('instruments-version')
    timestamp = datetime.fromisoformat(summary.findtext('start-date'))
    if timestamp.tzinfo is None or timestamp.utcoffset() != timestamp.astimezone(ZoneInfo(args.timezone)).utcoffset():
        raise ValueError('Trace timestamp offset does not match the supplied time zone')

    samples, read = table(args.samples, 'time-profile')
    if not samples:
        raise ValueError('No Time Profiler samples')
    main_thread_rows = sum(read(row, 'thread').get('fmt').startswith('Main Thread ') for row in samples)
    states = Counter(read(row, 'thread-state').get('fmt') for row in samples)
    hangs, read = table(args.hangs, 'potential-hangs')
    return {
        'base_commit': args.base_commit,
        'capture_date': timestamp.date().isoformat(),
        'capture_timezone': args.timezone,
        'capture_started_at': summary.findtext('start-date'),
        'device': {
            'model': device.get('model'),
            'chip': args.chip,
            'ram_gib': int(device.get('memory-size')) // 1024**3,
            'macos': device.get('os-version'),
            'xcode': version,
        },
        'fixture': {
            'people': 50,
            'calendar_days': 30,
            'month': '2026-11',
            'tasks_per_person': 20,
            'total_tasks': 1000,
            'client': 'DemoKshiftClient (synthetic fixture)',
            'configuration': 'macOS Debug, arm64',
        },
        'time_profiler': {
            'runs': len(runs),
            'input_sequences_in_run': args.input_sequences,
            'configured_time_limit_seconds': int(summary.findtext('time-limit').split()[0]),
            'trace_duration_seconds': float(summary.findtext('duration')),
            'sample_interval_us': int(run.find('.//table[@schema="time-sample"]').get('sample-rate-micro-seconds')),
            'thread_sample_rows': len(samples),
            'main_thread_sample_rows': main_thread_rows,
            'sample_rows_by_state': dict(states),
            'hang_reporting_threshold_ms': int(run.find('.//table[@schema="potential-hangs"]').get('hangs-threshold')),
            'hangs': [
                {
                    'start_ns': int(read(row, 'start-time').text),
                    'duration_ns': int(read(row, 'duration').text),
                    'classification': read(row, 'hang-type').get('fmt'),
                }
                for row in hangs
            ],
        },
    }


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('toc', type=Path)
    parser.add_argument('samples', type=Path)
    parser.add_argument('hangs', type=Path)
    parser.add_argument('--base-commit', required=True)
    parser.add_argument('--timezone', required=True)
    parser.add_argument('--chip', required=True)
    parser.add_argument('--input-sequences', type=int, required=True)
    print(json.dumps(summarize(parser.parse_args()), ensure_ascii=False, indent=2))
