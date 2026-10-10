"""CLI contract tests: every vault is temporary, never the user's notes."""
import datetime
from contextlib import ExitStack
import fcntl
import importlib.util
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time
import unittest
from unittest import mock

SCRIPT = Path(__file__).resolve().parents[1] / 'scripts' / 'starlight_tasks.py'


def bridge_module():
    spec = importlib.util.spec_from_file_location('starlight_tasks', SCRIPT)
    assert spec is not None and spec.loader is not None
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


class TaskCLI(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.vault = Path(self.temp.name).resolve() / 'Notes'
        self.vault.mkdir()

    def command(self, *args):
        return [sys.executable, str(SCRIPT), '--vault', str(self.vault), *args]

    def run_cli(self, *args, code=0):
        result = subprocess.run(self.command(*args), capture_output=True, text=True)
        self.assertEqual(result.returncode, code, result.stderr + result.stdout)
        return json.loads(result.stdout)

    def today(self):
        return self.vault / 'Daily' / (datetime.date.today().isoformat() + '.md')

    def test_code_examples_are_not_tasks_and_uppercase_markdown_is_scanned(self):
        path = self.vault / 'example.MD'
        path.write_text('```md\n- [ ] fake code task\n```\n~~~\n- [ ] fake too\n~~~\n- [ ] real task\n')
        tasks = self.run_cli('list', '--json')['tasks']
        self.assertEqual([t['text'] for t in tasks], ['real task'])
        result = self.run_cli('complete', 'real task')
        self.assertEqual(result['task']['path'], 'example.MD')
        self.assertIn('- [ ] fake code task', path.read_text())

    def test_add_and_list_preserve_title(self):
        text = '  fix that weird thing, pls!  '
        result = self.run_cli('add', text)
        self.assertEqual(result['status'], 'added')
        self.assertEqual(result['task']['line'], '- [ ] ' + text)
        self.assertEqual(result['task']['text'], text)
        self.assertFalse(result['task']['completed'])
        self.assertEqual(self.today().read_text(), '# todo\n- [ ] ' + text + '\n')
        self.assertEqual(self.run_cli('list', '--json')['tasks'], [result['task']])

    def test_complete_matches_unicode_preserves_bytes_and_is_idempotent(self):
        path = self.vault / 'notes.md'
        original = 'header\r\n\t*  [ ]\tCafe\u0301, DO it!  \r\nfooter'
        path.write_bytes(original.encode())
        result = self.run_cli('complete', ' CAFÉ, do IT! ')
        self.assertEqual(result['status'], 'completed')
        self.assertEqual(result['task']['line'], '\t*  [x]\tCafe\u0301, DO it!  ')
        self.assertEqual(path.read_bytes(), original.replace('[ ]', '[x]').encode())
        before = path.stat().st_ino
        self.assertEqual(self.run_cli('complete', 'café, do it!')['status'], 'already_completed')
        self.assertEqual(self.run_cli('add', 'café, do it!')['status'], 'exists')
        self.assertEqual(path.stat().st_ino, before)
        self.assertFalse(self.today().exists())

    def test_complete_missing_appends_exact_line_with_separator(self):
        self.today().parent.mkdir()
        self.today().write_bytes(b'prior note, no newline')
        (self.vault / 'z.md').write_text('- [ ] unrelated\n')
        text = 'ship it :)'
        result = self.run_cli('complete', text)
        self.assertEqual(result['status'], 'completed')
        self.assertEqual(result['task']['line'], '- [x] ship it :)')
        self.assertEqual(result['task']['line_number'], 4)
        self.assertEqual(self.today().read_bytes(), b'prior note, no newline\n\n# todo\n- [x] ship it :)\n')

    def test_later_tasks_reuse_heading(self):
        self.run_cli('add', 'first task')
        self.run_cli('complete', 'second task')
        self.assertEqual(self.today().read_text(), '# todo\n- [ ] first task\n- [x] second task\n')

    def test_reuses_existing_todo_section_before_journal(self):
        self.today().parent.mkdir()
        for heading in ['# todo', '## TODO', '**todo**']:
            with self.subTest(heading=heading):
                self.today().write_text('# morning\nhello\n\n' + heading + '\n- [ ] first\n\n# journal\nmy day\n- [ ] journal task\n')
                result = self.run_cli('add', 'new task')
                self.assertEqual(result['task']['text'], 'new task')
                self.assertEqual(self.today().read_text(), '# morning\nhello\n\n' + heading + '\n- [ ] first\n- [ ] new task\n\n# journal\nmy day\n- [ ] journal task\n')

    def test_adds_heading_before_existing_first_task(self):
        self.today().parent.mkdir()
        self.today().write_text('morning notes\n- [ ] existing\n\n# journal\nkeep this\n')
        self.run_cli('add', 'new task')
        self.assertEqual(self.today().read_text(), 'morning notes\n\n# todo\n- [ ] existing\n- [ ] new task\n\n# journal\nkeep this\n')

    def test_heading_in_code_block_is_not_reused(self):
        self.today().parent.mkdir()
        original = '```md\n# todo\n- [ ] example\n```\n'
        self.today().write_text(original)
        self.run_cli('add', 'real task')
        self.assertEqual(self.today().read_text(), original + '\n# todo\n- [ ] real task\n')

    def test_ambiguous_unfinished_refused_with_candidates(self):
        path = self.vault / 'a.md'
        content = '- [x] same\n- [ ] Same\n+ [ ] SAME\n'
        path.write_text(content)
        result = self.run_cli('complete', 'same', code=2)
        self.assertEqual(result['status'], 'ambiguous')
        self.assertEqual([t['line_number'] for t in result['candidates']], [2, 3])
        self.assertEqual(path.read_text(), content)
        self.assertEqual(self.run_cli('add', 'same')['status'], 'exists')
        path.write_text('- [x] same\n- [ ] Same\n')
        result = self.run_cli('complete', 'same')
        self.assertEqual(result['task']['line_number'], 2)
        self.assertEqual(path.read_text(), '- [x] same\n- [x] Same\n')

    def test_reject_invalid_titles_without_writes(self):
        for text in ['', '   ', 'a\nb', 'a\rb', 'a\tb', 'a\x1bb', 'a\x7fb', 'a\u2028b', 'a\u2029b']:
            with self.subTest(text=text):
                self.assertEqual(self.run_cli('add', text, code=2)['status'], 'error')
        self.assertEqual(list(self.vault.iterdir()), [])

    def test_append_refuses_unclosed_fence_without_changing_note(self):
        self.today().parent.mkdir()
        original = '```md\nunclosed example\n'
        self.today().write_text(original)
        self.assertEqual(self.run_cli('add', 'real task', code=2)['status'], 'error')
        self.assertEqual(self.today().read_text(), original)

    def test_empty_list(self):
        self.assertEqual(self.run_cli('list', '--json'), {'status': 'ok', 'tasks': []})

    def test_scan_scope_and_unfinished_duplicate_in_daily(self):
        (self.vault / 'Daily').mkdir()
        (self.vault / 'Nested').mkdir()
        (self.vault / 'a.md').write_text('- [X] root task\n')
        daily = self.vault / 'Daily' / 'old.md'
        daily.write_text('  1. [ ] Existing daily task\n')
        for path in [self.vault / '.hidden.md', self.vault / 'Daily' / '.hidden.md',
                     self.vault / 'Nested' / 'nested.md', self.vault / 'not-markdown.txt']:
            path.write_text('- [ ] ignored\n')
        tasks = self.run_cli('list', '--json')['tasks']
        self.assertEqual(len(tasks), 2)
        self.assertEqual({t['path'] for t in tasks}, {'a.md', 'Daily/old.md'})
        self.assertTrue(next(t for t in tasks if t['path'] == 'a.md')['completed'])
        result = self.run_cli('add', ' EXISTING daily task ')
        self.assertEqual(result['status'], 'exists')
        self.assertFalse(self.today().exists())
        self.assertEqual(daily.read_text(), '  1. [ ] Existing daily task\n')

    def test_parallel_existing_completions_preserve_every_task(self):
        path = self.vault / 'work.md'
        path.write_text(''.join('- [ ] job ' + str(i) + '\n' for i in range(12)))
        children = [subprocess.Popen(self.command('complete', 'job ' + str(i)),
                                    stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
                    for i in range(12)]
        for child in children:
            out, err = child.communicate(timeout=10)
            self.assertEqual(child.returncode, 0, out + err)
            self.assertEqual(json.loads(out)['status'], 'completed')
        self.assertEqual(path.read_text(), ''.join('- [x] job ' + str(i) + '\n' for i in range(12)))

    def test_external_conflict_refuses_overwrite_and_cleans_temporary(self):
        bridge = bridge_module()
        note = self.vault / 'task.md'
        for change in ('bytes', 'inode', 'new', 'symlink'):
            with self.subTest(change=change):
                note.unlink(missing_ok=True)
                if change != 'new':
                    note.write_bytes(b'- [ ] original\n')
                outside = self.vault.parent / 'outside.md'
                outside.write_bytes(b'- [ ] outside\n')
                with ExitStack() as stack:
                    vault = bridge.Vault(self.vault, stack)
                    vault.scan()
                    real_fsync = os.fsync

                    def external_edit(fd):
                        real_fsync(fd)
                        if change in ('inode', 'symlink'):
                            note.unlink()
                        if change == 'symlink':
                            note.symlink_to(outside)
                        elif change == 'inode':
                            note.write_bytes(b'- [ ] original\n')
                        else:
                            note.write_bytes(b'external writer wins\n')

                    with mock.patch.object(bridge.os, 'fsync', side_effect=external_edit):
                        with self.assertRaises((bridge.TaskError, OSError)):
                            vault.write('task.md', b'- [x] original\n')
                expected = b'- [ ] outside\n' if change == 'symlink' else (b'- [ ] original\n' if change == 'inode' else b'external writer wins\n')
                self.assertEqual(note.read_bytes(), expected)
                self.assertEqual(outside.read_bytes(), b'- [ ] outside\n')
                self.assertEqual(sorted(p.name for p in self.vault.iterdir()), ['.starlight.lock', 'task.md'])

    def test_replace_is_atomic_and_does_not_modify_hardlink_target(self):
        note = self.vault / 'task.md'
        outside = self.vault.parent / 'other.md'
        outside.write_text('- [ ] atomic\n')
        os.link(outside, note)
        note.chmod(0o640)
        inode = note.stat().st_ino
        self.run_cli('complete', 'atomic')
        self.assertNotEqual(note.stat().st_ino, inode)
        self.assertEqual(outside.read_text(), '- [ ] atomic\n')
        self.assertEqual(note.read_text(), '- [x] atomic\n')
        self.assertEqual(note.stat().st_mode & 0o777, 0o640)
        self.assertEqual(sorted(p.name for p in self.vault.iterdir()), ['.starlight.lock', 'task.md'])

    def test_lock_blocks_reads_and_writes_and_remains_persistent(self):
        lock = self.vault / '.starlight.lock'
        with lock.open('w') as handle:
            fcntl.flock(handle, fcntl.LOCK_EX)
            inode = lock.stat().st_ino
            children = [subprocess.Popen(self.command(*args), stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
                        for args in [('list', '--json'), ('complete', 'held')]]
            try:
                time.sleep(0.25)
                self.assertTrue(all(child.poll() is None for child in children))
                self.assertFalse(self.today().exists())
            finally:
                fcntl.flock(handle, fcntl.LOCK_UN)
                for child in children:
                    out, err = child.communicate(timeout=5)
                    self.assertEqual(child.returncode, 0, out + err)
        self.assertEqual(lock.stat().st_ino, inode)

    def test_concurrent_completions_have_one_line(self):
        children = [subprocess.Popen(self.command('complete', 'one shared task'),
                                    stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
                    for _ in range(12)]
        statuses = []
        for child in children:
            out, err = child.communicate(timeout=10)
            self.assertEqual(child.returncode, 0, out + err)
            statuses.append(json.loads(out)['status'])
        self.assertEqual(statuses.count('completed'), 1)
        self.assertEqual(statuses.count('already_completed'), 11)
        self.assertEqual(self.today().read_text(), '# todo\n- [x] one shared task\n')

    def test_symlinks_are_refused_without_touching_targets(self):
        outside = self.vault.parent / 'outside'
        outside.mkdir()
        note = outside / 'outside.md'
        note.write_text('- [ ] secret\n')
        for target, link in [(note, self.vault / 'linked.md'),
                             (outside, self.vault / 'Daily'),
                             (note, self.vault / '.starlight.lock')]:
            with self.subTest(link=link.name):
                if link.name == '.starlight.lock' and link.exists():
                    link.unlink()
                link.symlink_to(target)
                self.assertEqual(self.run_cli('complete', 'secret', code=2)['status'], 'error')
                self.assertEqual(note.read_text(), '- [ ] secret\n')
                link.unlink()
        original = self.vault
        alias = self.vault.parent / 'alias'
        alias.symlink_to(original)
        self.vault = alias
        self.assertEqual(self.run_cli('list', '--json', code=2)['status'], 'error')
        self.vault = original


if __name__ == '__main__':
    unittest.main()
