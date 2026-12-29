#!/usr/bin/env python3
"""Temporarily stage the separate SAF debug scene in a disposable CI checkout.

Normal exports exclude tools/. Only the explicit owner-dispatched SAF lane
moves the small runtime scripts and trusted generated manifest into a scene.
Restore the stock preset/project and remove that scene before APK audit.
"""
import argparse
import json
from pathlib import Path
import shutil

SOURCES = ("read_provider.gd", "android_documents.gd", "witness.gd", "screen.gd", "screen.tscn")
DEST = "diagnostics/android_saf_probe"
PROJECT = "project.godot"
PRESET = "export_presets.cfg"
MARKER = "owned-project.txt"
MAIN = 'run/main_scene="res://scenes/urgal_main.tscn"'
DIAGNOSTIC_MAIN = f'run/main_scene="res://{DEST}/screen.tscn"'


def once(data, old, new):
    if data.count(old) != 1:
        raise ValueError("unexpected stock Android configuration")
    return data.replace(old, new, 1)



def ethornell_preview_preset(stock):
    """Stage only a separate ordinary debug app; no diagnostic main scene."""
    header, sep, options = stock.partition("[preset.0.options]\n")
    if not sep or not header.startswith("[preset.0]\n") or 'name="Android ARM64"' not in header:
        raise ValueError("expected the stock Android ARM64 preset")
    header = once(header, 'custom_features=""', 'custom_features="urgal_ethornell_saf_preview"')
    options = once(options, 'package/unique_name="org.urgal.player.preview"',
                   'package/unique_name="org.urgal.player.preview.ethornell"')
    options = once(options, 'package/name="Urgal Preview"', 'package/name="Urgal Ethornell Preview"')
    return header + sep + options

def staged_config(project):
    orig_project = (project / PROJECT).read_text(encoding="utf-8")
    orig_preset = (project / PRESET).read_text(encoding="utf-8")
    if '[preset.0]' not in orig_preset or 'name="Android ARM64"' not in orig_preset:
        raise ValueError("expected the stock Android ARM64 preset")
    preset = once(orig_preset, 'custom_features=""', 'custom_features="urgal_saf_probe"')
    preset = once(preset, 'package/unique_name="org.urgal.player.preview"',
                  'package/unique_name="org.urgal.player.preview.saf"')
    preset = once(preset, 'package/name="Urgal Preview"', 'package/name="Urgal SAF Preview"')
    include = [line for line in preset.splitlines() if line.startswith('include_filter="')]
    if len(include) != 1 or not include[0].endswith('"'):
        raise ValueError("unexpected Android resource include list")
    preset = once(preset, include[0], include[0][:-1] + f',{DEST}/fixture_manifest.json"')
    return once(orig_project, MAIN, DIAGNOSTIC_MAIN), preset


def stage(project, manifest, backup):
    project = project.resolve(strict=True)
    dest = project / DEST
    if dest.exists() or dest.is_symlink() or dest.parent.is_symlink():
        raise FileExistsError("diagnostic scene destination must be absent")
    if not manifest.is_file() or manifest.is_symlink() or manifest.stat().st_size > 16384:
        raise ValueError("expected tiny generated fixture manifest")
    # Detailed fixture/hash admission happens again on the device.
    content = json.loads(manifest.read_bytes())
    if not isinstance(content, dict) or content.get("schema") != 1 or not isinstance(content.get("files"), dict):
        raise ValueError("invalid generated manifest")
    project_config, preset_config = staged_config(project)
    backup.mkdir()
    for name in (PROJECT, PRESET):
        shutil.copyfile(project / name, backup / name)
    dest.parent.mkdir(exist_ok=True)
    dest.mkdir()
    try:
        (backup / MARKER).write_text(str(project), encoding="utf-8")
        for name in SOURCES:
            shutil.copyfile(Path(__file__).with_name(name), dest / name)
        shutil.copyfile(manifest, dest / "fixture_manifest.json")
        (project / PROJECT).write_text(project_config, encoding="utf-8")
        (project / PRESET).write_text(preset_config, encoding="utf-8")
    except BaseException:
        for name in (PROJECT, PRESET):
            shutil.copyfile(backup / name, project / name)
        shutil.rmtree(dest)
        shutil.rmtree(backup)
        raise


def restore(project, backup):
    project = project.resolve(strict=True)
    if (backup / MARKER).read_text(encoding="utf-8") != str(project):
        raise ValueError("backup belongs to another checkout")
    dest = project / DEST
    if dest.is_symlink() or dest.parent.is_symlink():
        raise ValueError("refusing a linked diagnostic scene path")
    for name in (PROJECT, PRESET):
        shutil.copyfile(backup / name, project / name)
    if dest.exists():
        shutil.rmtree(dest)
    shutil.rmtree(backup)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    subs = parser.add_subparsers(dest="action", required=True)
    for name in ("stage", "restore"):
        p = subs.add_parser(name)
        p.add_argument("--project", type=Path, required=True)
        p.add_argument("--backup", type=Path, required=True)
        if name == "stage":
            p.add_argument("--manifest", type=Path, required=True)
    args = parser.parse_args()
    if args.action == "stage":
        stage(args.project, args.manifest, args.backup)
    else:
        restore(args.project, args.backup)


if __name__ == "__main__":
    main()
