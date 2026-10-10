#!/usr/bin/env python3
"""Local-only Markdown task bridge. All command results are JSON.

Use add for commitments; use complete only after independently verifying work.
Match NFC/casefold/trimmed titles; preserve the original Markdown wording.
The vault must already exist. Symlinks (including vault ancestors) are refused.
The persistent .starlight.lock serializes reads/writes with cooperating Starlight
processes; inode/byte checks cannot eliminate arbitrary external-editor races.
"""
import argparse
from contextlib import ExitStack
import datetime
import fcntl
import json
import os
from pathlib import Path
import re
import stat
import unicodedata
import uuid

TASK = re.compile(r'^[ \t]*(?:[-+*]|\d+[.)])[ \t]+\[([ xX])\][ \t](.*)$')
DIR_FLAGS = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW | os.O_CLOEXEC
FILE_FLAGS = os.O_NOFOLLOW | os.O_CLOEXEC | os.O_NONBLOCK


class TaskError(Exception):
    pass


def key(text):
    return unicodedata.normalize('NFC', text).casefold().strip()


def parse_tasks(data, path):
    tasks = []
    fence = None
    for number, line in enumerate(data.decode('utf-8').splitlines(), 1):
        marker = re.match(r'^ {0,3}(`{3,}|~{3,})(.*)$', line)
        if fence:
            if marker and marker[1][0] == fence[0] and len(marker[1]) >= fence[1] and not marker[2].strip():
                fence = None
            continue
        if marker:
            fence = (marker[1][0], len(marker[1]))
            continue
        match = TASK.match(line)
        if match:
            tasks.append({'path': path, 'line_number': number, 'line': line,
                          'text': match[2], 'completed': match[1] != ' '})
    return tasks


def insert_task(data, path, text, completed):
    """Reuse the todo section, creating its heading before the first task."""
    lines = data.decode('utf-8').splitlines(keepends=True)
    headings = []
    todo = None
    fence = None
    for index, line in enumerate(lines):
        marker = re.match(r'^ {0,3}(`{3,}|~{3,})(.*)$', line.rstrip('\r\n'))
        if fence:
            if marker and marker[1][0] == fence[0] and len(marker[1]) >= fence[1] and not marker[2].strip():
                fence = None
            continue
        if marker:
            fence = (marker[1][0], len(marker[1]))
            continue
        heading = re.match(r'^ {0,3}(#{1,6})[ \t]+(.+?)\s*#*\s*$', line.rstrip('\r\n'))
        if heading:
            depth = len(heading[1])
            headings.append((index, depth))
            if todo is None and key(heading[2]) in {'todo', 'to-do', 'todos', 'to-dos'}:
                todo = (index, depth)
        elif todo is None and key(line) in {'**todo**', '**to-do**', '**todos**', '**to-dos**'}:
            todo = (index, 6)
    if fence:
        raise TaskError("Today's note ends inside a code fence; close it before adding tasks.")
    if todo is None:
        existing = parse_tasks(data, path)
        index = existing[0]['line_number'] - 1 if existing else len(lines)
        if index and not lines[index - 1].endswith(('\n', '\r')):
            lines[index - 1] += '\n'
        prefix = ['\n'] if index and lines[index - 1].strip() else []
        lines[index:index] = prefix + ['# todo\n']
        end = next((position + len(prefix) + 1 for position, depth in headings
                    if position >= index and depth == 1), len(lines))
    else:
        end = next((index for index, depth in headings if index > todo[0] and depth <= todo[1]), len(lines))
    while end and not lines[end - 1].strip():
        end -= 1
    if end and not lines[end - 1].endswith(('\n', '\r')):
        lines[end - 1] += '\n'
    marker = 'x' if completed else ' '
    lines.insert(end, '- [' + marker + '] ' + text + '\n')
    return ''.join(lines).encode('utf-8'), end + 1


class Vault:
    """Descriptor-relative access: never traverse a symlink, including ancestors."""
    def __init__(self, path, stack):
        self.stack = stack
        self.root = self.owned(os.open('/', DIR_FLAGS))
        for part in Path(os.path.abspath(path.expanduser())).parts[1:]:
            self.root = self.owned(os.open(part, DIR_FLAGS, dir_fd=self.root))
        self.lock = self.owned(os.open('.starlight.lock', os.O_RDWR | os.O_CREAT | FILE_FLAGS,
                                       0o600, dir_fd=self.root))
        if not stat.S_ISREG(os.fstat(self.lock).st_mode):
            raise TaskError('Lock must be a regular file')
        fcntl.flock(self.lock, fcntl.LOCK_EX)
        self.stack.callback(fcntl.flock, self.lock, fcntl.LOCK_UN)
        self.daily = None

    def owned(self, fd):
        self.stack.callback(os.close, fd)
        return fd

    def daily_fd(self, create=False):
        if self.daily is None:
            if create:
                try:
                    os.mkdir('Daily', 0o700, dir_fd=self.root)
                except FileExistsError:
                    pass
            try:
                self.daily = self.owned(os.open('Daily', DIR_FLAGS, dir_fd=self.root))
            except FileNotFoundError:
                if create:
                    raise
        return self.daily

    def parent(self, path):
        return self.daily_fd(create=True) if path.startswith('Daily/') else self.root

    def read(self, path):
        fd = os.open(Path(path).name, os.O_RDONLY | FILE_FLAGS, dir_fd=self.parent(path))
        with os.fdopen(fd, 'rb') as source:
            info = os.fstat(source.fileno())
            if not stat.S_ISREG(info.st_mode):
                raise TaskError('Notes must be regular files: ' + path)
            return source.read(), info

    def scan(self):
        paths = []
        for prefix, fd in [('', self.root), ('Daily/', self.daily_fd())]:
            if fd is not None:
                paths.extend(prefix + name for name in os.listdir(fd)
                             if name.lower().endswith('.md') and not name.startswith('.'))
        tasks = []
        self.snapshots = {}
        for path in sorted(paths):
            data, info = self.read(path)
            self.snapshots[path] = (data, info)
            tasks.extend(parse_tasks(data, path))
        return tasks

    def write(self, path, data):
        parent = self.parent(path)
        name = Path(path).name
        temporary = '.starlight-task-' + uuid.uuid4().hex
        previous = self.snapshots.get(path)
        mode = stat.S_IMODE(previous[1].st_mode) if previous else 0o600
        fd = os.open(temporary, os.O_WRONLY | os.O_CREAT | os.O_EXCL | FILE_FLAGS,
                     0o600, dir_fd=parent)
        try:
            with os.fdopen(fd, 'wb') as output:
                output.write(data)
                output.flush()
                os.fchmod(output.fileno(), mode)
                os.fsync(output.fileno())
            if previous is None:
                # Publish complete contents exclusively: never clobber a new arrival.
                os.link(temporary, name, src_dir_fd=parent, dst_dir_fd=parent,
                        follow_symlinks=False)
            else:
                current, info = self.read(path)
                old_data, old_info = previous
                if (info.st_dev, info.st_ino) != (old_info.st_dev, old_info.st_ino) or current != old_data:
                    raise TaskError('External edit conflict: ' + path)
                # Advisory lock protects cooperating writers. An arbitrary editor
                # can still race between this final check and rename.
                os.replace(temporary, name, src_dir_fd=parent, dst_dir_fd=parent)
        finally:
            try:
                os.unlink(temporary, dir_fd=parent)
            except FileNotFoundError:
                pass
        actual, _ = self.read(path)
        if actual != data:
            raise TaskError('Read-back conflict: ' + path)
        return parse_tasks(actual, path)


def run(vault, command, text=None):
    tasks = vault.scan()
    if command == 'list':
        return {'status': 'ok', 'tasks': tasks}
    assert text is not None
    matches = [task for task in tasks if key(task['text']) == key(text)]
    if matches:
        unfinished = [task for task in matches if not task['completed']]
        if command == 'complete' and len(unfinished) > 1:
            return {'status': 'ambiguous', 'candidates': unfinished}
        task = (unfinished or matches)[0]
        if command == 'add' or task['completed']:
            return {'status': 'exists' if command == 'add' else 'already_completed', 'task': task}
        data, _ = vault.snapshots[task['path']]
        lines = data.decode('utf-8').splitlines(keepends=True)
        index = task['line_number'] - 1
        line = lines[index]
        match = TASK.match(line.rstrip('\r\n'))
        assert match is not None
        lines[index] = line[:match.start(1)] + 'x' + line[match.end(1):]
        verified = vault.write(task['path'], ''.join(lines).encode('utf-8'))
        return {'status': 'completed', 'task': next(t for t in verified if t['line_number'] == index + 1)}
    path = 'Daily/' + datetime.date.today().isoformat() + '.md'
    data = vault.snapshots[path][0] if path in vault.snapshots else b''
    planned, line_number = insert_task(data, path, text, command == 'complete')
    verified = vault.write(path, planned)
    return {'status': 'completed' if command == 'complete' else 'added',
            'task': next(task for task in verified if task['line_number'] == line_number)}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--vault', type=Path, default=Path.home() / 'Library/Application Support/Starlight/Notes')
    commands = parser.add_subparsers(dest='command', required=True)
    commands.add_parser('list').add_argument('--json', action='store_true', help='JSON (also the default)')
    for command in ('add', 'complete'):
        commands.add_parser(command).add_argument('text')
    args = parser.parse_args()
    try:
        text = getattr(args, 'text', None)
        if text is not None and (not text.strip() or any(
                unicodedata.category(c) in {'Cc', 'Cs', 'Zl', 'Zp'} for c in text)):
            raise TaskError('Task title must be nonempty, single-line, and contain no control characters.')
        with ExitStack() as stack:
            result = run(Vault(args.vault, stack), args.command, text)
    except (OSError, UnicodeError, TaskError) as error:
        result = {'status': 'error', 'error': str(error)}
    print(json.dumps(result, ensure_ascii=False))
    return 2 if result['status'] in {'error', 'ambiguous'} else 0


if __name__ == '__main__':
    raise SystemExit(main())
