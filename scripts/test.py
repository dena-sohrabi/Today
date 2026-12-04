#!/usr/bin/env python3
"""Run storage XCTest plus independent UI interaction and document-model checks."""
import os
from pathlib import Path
import platform
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
env = dict(os.environ, TODAY_CORE_ONLY='1')
base = ['swift', 'test', '--scratch-path', '.build-core']
subprocess.run(base, cwd=root, env=env, check=True)
bin_dir = Path(subprocess.check_output(['swift', 'build', '--scratch-path', '.build-core', '--show-bin-path'], cwd=root, env=env, text=True).strip())
# Xcode 27's Swift build engine and the traditional SwiftPM layout differ.
core = list(bin_dir.glob('TodayCore.o')) or list((bin_dir / 'TodayCore.build').glob('*.o'))
modules = bin_dir / 'Modules' if (bin_dir / 'Modules').exists() else bin_dir
if not core:
    raise RuntimeError('Cannot locate built TodayCore objects')
with tempfile.TemporaryDirectory(prefix='today-ui-tests-') as directory:
    for name, sources, linking in [
        ('InteractionTests', ['Sources/TodayApp/EditorInteraction.swift'], False),
        ('TimeInsertionTests', ['Sources/TodayApp/TimeInsertion.swift'], False),
        ('ModelTests', ['Sources/TodayApp/WorkspaceModel.swift'], True),
        ('TaskThreadServiceTests', ['Sources/TodayApp/TaskThreadService.swift'], False),
    ]:
        output = str(Path(directory) / name)
        command = ['swiftc', '-target', platform.machine() + '-apple-macosx14.0']
        if linking:
            command += ['-I', str(modules)] + [str(p) for p in core]
        command += sources + ['Tests/TodayUITests/' + name + '.swift', '-o', output]
        subprocess.run(command, cwd=root, check=True)
        subprocess.run([output], cwd=root, check=True)
print('Today storage, interaction, and document-model checks passed.')
