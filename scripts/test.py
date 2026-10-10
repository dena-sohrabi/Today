#!/usr/bin/env python3
"""Run storage XCTest plus independent UI interaction and document-model checks."""
import os
from pathlib import Path
import platform
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
env = dict(os.environ, STARLIGHT_CORE_ONLY='1')
base = ['swift', 'test', '--scratch-path', '.build-core']
subprocess.run(base, cwd=root, env=env, check=True)
bin_dir = Path(subprocess.check_output(['swift', 'build', '--scratch-path', '.build-core', '--show-bin-path'], cwd=root, env=env, text=True).strip())
# Xcode 27's Swift build engine and the traditional SwiftPM layout differ.
core = list(bin_dir.glob('StarlightCore.o')) or list((bin_dir / 'StarlightCore.build').glob('*.o'))
modules = bin_dir / 'Modules' if (bin_dir / 'Modules').exists() else bin_dir
if not core:
    raise RuntimeError('Cannot locate built StarlightCore objects')
with tempfile.TemporaryDirectory(prefix='starlight-ui-tests-') as directory:
    for name, sources, linking in [
        ('InteractionTests', ['Sources/StarlightApp/EditorInteraction.swift'], False),
        ('TimeInsertionTests', ['Sources/StarlightApp/TimeInsertion.swift'], False),
        ('ModelTests', ['Sources/StarlightApp/WorkspaceModel.swift'], True),
        ('TaskThreadServiceTests', ['Sources/StarlightApp/TaskThreadService.swift'], False),
    ]:
        output = str(Path(directory) / name)
        command = ['swiftc', '-target', platform.machine() + '-apple-macosx14.0']
        if linking:
            command += ['-I', str(modules)] + [str(p) for p in core]
        command += sources + ['Tests/StarlightUITests/' + name + '.swift', '-o', output]
        subprocess.run(command, cwd=root, check=True)
        subprocess.run([output], cwd=root, check=True)
print('Starlight storage, interaction, and document-model checks passed.')
