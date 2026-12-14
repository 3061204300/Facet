#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""Run the organizer against in-memory HTTP and layout fixtures with no iOS SDK or credentials."""
import argparse
from pathlib import Path
import subprocess
import tempfile

scripts = Path(__file__).resolve().parent
core = scripts.parent / 'Sources' / 'Core'


def source():
    icons = (core / 'IconThemeStore.swift').read_text(encoding='utf-8')
    app = icons[icons.index('struct HomeScreenApp:'):icons.index('struct ThemedIconRecord:')]
    store = (core / 'HomeOrganizerStore.swift').read_text(encoding='utf-8')
    store = store[:store.index('@MainActor\nfinal class HomeOrganizerModel')].replace('import SwiftUI', '')
    # Keep the actual planner, validation, preview, apply, backup and restore code.
    # The legacy migration is the only direct disk access outside the layout adapter.
    start = store.index('    private func migrateLegacyIfNeeded() {')
    end = store.index('    var hasOriginalBackup:', start)
    store = store[:start] + '    private func migrateLegacyIfNeeded() {}\n' + store[end:]
    client = (core / 'OrganizerAPIClient.swift').read_text(encoding='utf-8')
    assert client.count('session: URLSession') == 2
    client = client.replace('session: URLSession', 'session: FixtureSession')
    tests = (scripts / 'OrganizerTests.swift').read_text(encoding='utf-8')
    return '\n'.join([tests, app, store, client])


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--emit', type=Path, help='Write test source for a custom Swift toolchain')
    args = parser.parse_args()
    if args.emit:
        args.emit.write_text(source(), encoding='utf-8')
    else:
        with tempfile.TemporaryDirectory() as directory:
            swift = Path(directory) / 'Suite.swift'
            binary = Path(directory) / 'Suite'
            swift.write_text(source(), encoding='utf-8')
            subprocess.run(['swiftc', '-swift-version', '5', '-parse-as-library', str(swift), '-o', str(binary)], check=True)
            subprocess.run([str(binary)], check=True)
