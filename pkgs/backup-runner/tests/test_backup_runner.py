"""Unit tests for the rustic backup runner."""

from __future__ import annotations

import importlib.util
import json
import os
import signal
import stat
import sys
import time
from pathlib import Path

import pytest

MODULE_PATH = Path(__file__).resolve().parents[1] / "backup_runner.py"
SPEC = importlib.util.spec_from_file_location("backup_runner", MODULE_PATH)
assert SPEC and SPEC.loader
backup_runner = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(backup_runner)

FAKE_SCRIPT = r"""
import json
import os
import sys
from pathlib import Path

name = Path(sys.argv[0]).name
args = sys.argv[1:]
log = os.environ.get("FAKE_LOG")
if log:
    with open(log, "a", encoding="utf-8") as handle:
        handle.write(" ".join([name, *args]) + "\n")


def fail(message):
    print(message, file=sys.stderr)
    raise SystemExit(1)


if name == "zfs":
    state_path = Path(os.environ["FAKE_ZFS_STATE"])
    state = json.loads(state_path.read_text(encoding="utf-8"))
    if args[:1] == ["list"] and "-p" in args:
        for dataset, mountpoint in state.get("datasets", {}).items():
            print(f"{dataset}\t{mountpoint}")
        raise SystemExit(0)
    if args[:1] == ["list"]:
        ref = args[-1]
        if ref in state.get("snapshots", []):
            print(ref)
            raise SystemExit(0)
        fail(f"cannot open {ref}: dataset does not exist")
    if args[:1] == ["snapshot"]:
        if os.environ.get("FAKE_ZFS_SNAPSHOT_FAIL"):
            fail("snapshot failed")
        snapshots = state.setdefault("snapshots", [])
        for ref in args[1:]:
            if ref not in snapshots:
                snapshots.append(ref)
        state_path.write_text(json.dumps(state), encoding="utf-8")
        raise SystemExit(0)
    if args[:1] == ["destroy"]:
        ref = args[1]
        fail_match = os.environ.get("FAKE_ZFS_DESTROY_FAIL", "")
        if fail_match and fail_match in ref:
            fail(f"cannot destroy {ref}: snapshot is busy")
        snapshots = state.get("snapshots", [])
        if ref not in snapshots:
            fail(f"cannot destroy {ref}: dataset does not exist")
        snapshots.remove(ref)
        state_path.write_text(json.dumps(state), encoding="utf-8")
        raise SystemExit(0)
    if args[:1] == ["rename"]:
        old, new = args[1], args[2]
        snapshots = state.get("snapshots", [])
        if old not in snapshots:
            fail(f"cannot rename {old}: dataset does not exist")
        snapshots[snapshots.index(old)] = new
        state_path.write_text(json.dumps(state), encoding="utf-8")
        raise SystemExit(0)
    if args[:1] == ["diff"]:
        if os.environ.get("FAKE_ZFS_DIFF_FAIL"):
            fail("diff failed")
        output = os.environ.get("FAKE_ZFS_DIFF_OUTPUT")
        if output:
            print(output)
        raise SystemExit(0)
    fail(f"unsupported zfs args: {args}")
if name == "systemctl":
    if args[:1] == ["stop"] and os.environ.get("FAKE_SYSTEMCTL_FAIL_STOP") == args[1]:
        fail("stop failed")
    if args[:1] == ["start"] and os.environ.get("FAKE_SYSTEMCTL_FAIL_START") == args[1]:
        fail("start failed")
    raise SystemExit(0)
if name == "fsfreeze":
    if args[:1] == ["--freeze"] and os.environ.get("FAKE_FSFREEZE_FAIL_FREEZE"):
        fail("freeze failed")
    if args[:1] == ["--unfreeze"] and os.environ.get("FAKE_FSFREEZE_FAIL_UNFREEZE"):
        fail("unfreeze failed")
    raise SystemExit(0)
if name in ("mount", "umount"):
    if name == "mount" and os.environ.get("FAKE_MOUNT_FAIL"):
        fail("mount failed")
    if name == "umount" and os.environ.get("FAKE_UMOUNT_FAIL"):
        fail("umount failed")
    raise SystemExit(0)
if name == "rustic":
    if "cat" in args and "config" in args:
        if os.environ.get("FAKE_RUSTIC_CONFIG", "1") == "0":
            fail("No repository config file found")
        print("config")
        raise SystemExit(0)
    if "forget" in args and os.environ.get("FAKE_RUSTIC_FORGET_FAIL"):
        fail("forget failed")
    if "backup" in args and os.environ.get("FAKE_RUSTIC_BACKUP_FAIL"):
        fail("backup failed")
    raise SystemExit(0)
fail(f"unknown command {name}")
"""


class FakeEnv:
    def __init__(self, root: Path, log: Path, state: Path):
        self.root = root
        self.log = log
        self.state = state

    def events(self) -> list[str]:
        return [
            line for line in self.log.read_text(encoding="utf-8").splitlines() if line
        ]

    def clear_events(self) -> None:
        self.log.write_text("", encoding="utf-8")

    def _read_state(self) -> dict:
        return json.loads(self.state.read_text(encoding="utf-8"))

    def _write_state(self, state: dict) -> None:
        self.state.write_text(json.dumps(state), encoding="utf-8")

    def set_datasets(self, datasets: dict[str, str]) -> None:
        state = self._read_state()
        state["datasets"] = datasets
        self._write_state(state)

    def set_snapshots(self, snapshots: list[str]) -> None:
        state = self._read_state()
        state["snapshots"] = snapshots
        self._write_state(state)

    def snapshots(self) -> list[str]:
        return self._read_state().get("snapshots", [])


@pytest.fixture
def fake_env(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> FakeEnv:
    bin_dir = tmp_path / "bin"
    bin_dir.mkdir()
    script = bin_dir / "fake_command.py"
    script.write_text(f"#!{sys.executable}\n{FAKE_SCRIPT}", encoding="utf-8")
    script.chmod(0o755)
    for name in ("zfs", "systemctl", "fsfreeze", "mount", "umount", "rustic"):
        (bin_dir / name).symlink_to(script)
    log = tmp_path / "events.log"
    log.write_text("", encoding="utf-8")
    state = tmp_path / "zfs.json"
    state.write_text(json.dumps({"datasets": {}, "snapshots": []}), encoding="utf-8")
    for key in list(os.environ):
        if key.startswith("FAKE_"):
            monkeypatch.delenv(key, raising=False)
    monkeypatch.setenv("PATH", f"{bin_dir}:{os.environ['PATH']}")
    monkeypatch.setenv("FAKE_LOG", str(log))
    monkeypatch.setenv("FAKE_ZFS_STATE", str(state))
    return FakeEnv(tmp_path, log, state)


def make_plan(tmp_path: Path, **overrides) -> dict:
    password = tmp_path / "password"
    password.write_text("secret\n", encoding="utf-8")
    plan = {
        "mode": "backup",
        "policy": "critical",
        "repository": "s3:test",
        "password_file": str(password),
        "cache_dir": str(tmp_path / "cache"),
        "staging_root": str(tmp_path / "staging"),
        "persistence_root": "/persist",
        "keep": {"hourly": 1, "daily": 0, "weekly": 0, "monthly": 0},
        "entries": [],
        "declared_paths": [],
    }
    plan.update(overrides)
    return plan


def single_entry(restore_group: str = "data", **overrides) -> dict:
    entry = {
        "path": "/tank/data",
        "kind": "directory",
        "consistency": "snapshot",
        "stopServices": [],
        "preSnapshot": None,
        "postSnapshot": None,
        "restoreGroup": restore_group,
    }
    entry.update(overrides)
    return entry


def test_slug_and_group_collisions():
    entries = [
        {"path": "/var/lib/a", "restoreGroup": "my group"},
        {"path": "/var/lib/b", "restoreGroup": "my_group"},
    ]
    with pytest.raises(RuntimeError, match="collide after slugging"):
        backup_runner.group_entries(entries)

    groups = backup_runner.group_entries(
        [
            {"path": "/var/lib/a"},
            {"path": "/var/lib/b"},
        ]
    )
    assert set(groups) == {
        backup_runner.slug("path:/var/lib/a"),
        backup_runner.slug("path:/var/lib/b"),
    }


def test_snapshot_group_hook_order_and_atomic_snapshot(fake_env: FakeEnv):
    entries = [
        single_entry(
            "app",
            consistency="hook",
            stopServices=["a.service", "b.service"],
            preSnapshot="printf 'pre\\n' >> \"$FAKE_LOG\"",
            postSnapshot="printf 'post\\n' >> \"$FAKE_LOG\"",
        )
    ]
    created = backup_runner.snapshot_group(
        entries, ["tank/a", "tank/b"], "backup-critical-app-work"
    )
    assert created == ["tank/a", "tank/b"]
    relevant = [
        event
        for event in fake_env.events()
        if event.startswith(("systemctl", "zfs snapshot", "pre", "post"))
    ]
    assert relevant == [
        "systemctl stop b.service",
        "systemctl stop a.service",
        "pre",
        "zfs snapshot tank/a@backup-critical-app-work tank/b@backup-critical-app-work",
        "post",
        "systemctl start b.service",
        "systemctl start a.service",
    ]


def test_snapshot_group_unfreezes_and_restarts_services_on_failure(
    fake_env: FakeEnv, monkeypatch: pytest.MonkeyPatch
):
    monkeypatch.setenv("FAKE_ZFS_SNAPSHOT_FAIL", "1")
    entries = [
        single_entry(
            "app",
            consistency="hook",
            stopServices=["a.service"],
            preSnapshot="printf 'pre\\n' >> \"$FAKE_LOG\"",
            postSnapshot="printf 'post\\n' >> \"$FAKE_LOG\"",
        )
    ]
    with pytest.raises(RuntimeError, match="command failed"):
        backup_runner.snapshot_group(
            entries,
            ["tank/a", "tank/b"],
            "backup-critical-app-work",
            freeze_mounts=["/persist/data"],
        )
    events = fake_env.events()

    def index(needle: str) -> int:
        matches = [i for i, event in enumerate(events) if event == needle]
        assert matches, f"missing event {needle!r} in {events}"
        return matches[0]

    assert index("fsfreeze --freeze /persist/data") < index(
        "fsfreeze --unfreeze /persist/data"
    )
    assert index("fsfreeze --unfreeze /persist/data") < index("post")
    assert index("post") < index("systemctl start a.service")
    assert fake_env.snapshots() == []


def test_zfs_changed_reads_diff_output(
    fake_env: FakeEnv, monkeypatch: pytest.MonkeyPatch
):
    assert backup_runner.zfs_changed("tank/data", "baseline", "work") is False
    monkeypatch.setenv("FAKE_ZFS_DIFF_OUTPUT", "M\t/foo")
    assert backup_runner.zfs_changed("tank/data", "baseline", "work") is True
    monkeypatch.delenv("FAKE_ZFS_DIFF_OUTPUT")
    monkeypatch.setenv("FAKE_ZFS_DIFF_FAIL", "1")
    assert backup_runner.zfs_changed("tank/data", "baseline", "work") is True


def test_backup_group_skips_unchanged_dataset(fake_env: FakeEnv, tmp_path: Path):
    fake_env.set_datasets({"tank/data": "/persist/tank/data"})
    fake_env.set_snapshots(["tank/data@backup-critical-data-baseline"])
    entry = single_entry()
    plan = make_plan(tmp_path, entries=[entry], declared_paths=["/tank/data"])
    datasets = [("tank/data", "/persist/tank/data")]
    rustic = backup_runner.Rustic(plan)

    result = backup_runner.backup_group(plan, "data", [entry], datasets, rustic)

    assert result is False
    assert fake_env.snapshots() == ["tank/data@backup-critical-data-baseline"]
    assert not any(" backup " in event for event in fake_env.events())


def test_backup_group_backs_up_and_rotates_baseline(
    fake_env: FakeEnv, tmp_path: Path, monkeypatch: pytest.MonkeyPatch
):
    fake_env.set_datasets({"tank/data": "/persist/tank/data"})
    fake_env.set_snapshots(["tank/data@backup-critical-data-baseline"])
    monkeypatch.setenv("FAKE_ZFS_DIFF_OUTPUT", "M\t/foo")
    entry = single_entry()
    plan = make_plan(tmp_path, entries=[entry], declared_paths=["/tank/data"])
    datasets = [("tank/data", "/persist/tank/data")]
    rustic = backup_runner.Rustic(plan)

    assert backup_runner.backup_group(plan, "data", [entry], datasets, rustic) is True
    assert fake_env.snapshots() == ["tank/data@backup-critical-data-baseline"]
    events = fake_env.events()
    assert any(" backup " in event and "--tag group:data" in event for event in events)
    assert any(
        "zfs rename tank/data@backup-critical-data-work" in event for event in events
    )


def test_backup_group_rotates_baseline_before_forget_failure(
    fake_env: FakeEnv, tmp_path: Path, monkeypatch: pytest.MonkeyPatch
):
    fake_env.set_datasets({"tank/data": "/persist/tank/data"})
    monkeypatch.setenv("FAKE_RUSTIC_FORGET_FAIL", "1")
    entry = single_entry()
    plan = make_plan(tmp_path, entries=[entry], declared_paths=["/tank/data"])
    datasets = [("tank/data", "/persist/tank/data")]
    rustic = backup_runner.Rustic(plan)

    with pytest.raises(RuntimeError, match="command failed"):
        backup_runner.backup_group(plan, "data", [entry], datasets, rustic)

    assert fake_env.snapshots() == ["tank/data@backup-critical-data-baseline"]
    events = fake_env.events()
    backup_index = next(
        i
        for i, event in enumerate(events)
        if " backup " in event and event.startswith("rustic")
    )
    rename_index = next(i for i, event in enumerate(events) if "zfs rename " in event)
    forget_index = next(i for i, event in enumerate(events) if " forget " in event)
    assert backup_index < rename_index < forget_index


def test_check_nested_dataset_requires_separate_entry(fake_env: FakeEnv):
    datasets = [
        ("tank/data/child", "/persist/tank/data/child"),
        ("tank/data", "/persist/tank/data"),
    ]
    entry = {"path": "/tank/data"}
    plan = {
        "persistence_root": "/persist",
        "entries": [entry],
        "declared_paths": ["/tank/data"],
    }
    resolved = [(entry, "tank/data", "")]
    with pytest.raises(RuntimeError, match="nested dataset tank/data/child"):
        backup_runner.check_nested_datasets(plan, [entry], resolved, datasets)

    plan["declared_paths"] = ["/tank/data", "/tank/data/child"]
    backup_runner.check_nested_datasets(plan, [entry], resolved, datasets)


def test_zfs_destroy_missing_is_quiet_and_failure_raises(
    fake_env: FakeEnv, monkeypatch: pytest.MonkeyPatch
):
    assert backup_runner.zfs_destroy("tank/data", "missing") is False
    assert not any(" destroy " in event for event in fake_env.events())

    fake_env.set_snapshots(["tank/data@present"])
    monkeypatch.setenv("FAKE_ZFS_DESTROY_FAIL", "tank/data@present")
    with pytest.raises(RuntimeError, match="snapshot is busy"):
        backup_runner.zfs_destroy("tank/data", "present")


def test_write_metrics_uses_safe_temp_and_permissions(tmp_path: Path):
    textfile = tmp_path / "textfile"
    textfile.mkdir()
    textfile.chmod(0o755)
    victim = tmp_path / "victim"
    victim.write_text("safe", encoding="utf-8")
    (textfile / "backup-critical.prom.tmp").symlink_to(victim)
    target = textfile / "backup-critical.prom"
    target.symlink_to(victim)
    plan = {"textfile_path": str(target), "policy": "critical"}

    backup_runner.write_metrics(plan, time.monotonic())

    assert victim.read_text(encoding="utf-8") == "safe"
    assert target.is_file() and not target.is_symlink()
    content = target.read_text(encoding="utf-8")
    assert 'backup_last_success_timestamp_seconds{policy="critical"}' in content
    assert stat.S_IMODE(target.stat().st_mode) == 0o644
    leftovers = [
        path.name
        for path in textfile.iterdir()
        if path.name not in ("backup-critical.prom", "backup-critical.prom.tmp")
    ]
    assert leftovers == []
    assert (textfile / "backup-critical.prom.tmp").is_symlink()


def test_write_metrics_refuses_writable_directory(
    tmp_path: Path, capsys: pytest.CaptureFixture[str]
):
    textfile = tmp_path / "textfile"
    textfile.mkdir()
    textfile.chmod(0o777)
    target = textfile / "backup-critical.prom"
    plan = {"textfile_path": str(target), "policy": "critical"}

    backup_runner.write_metrics(plan, time.monotonic())

    assert not target.exists()
    assert "refusing to write metrics" in capsys.readouterr().err


def test_write_metrics_creates_readable_parent_and_file(tmp_path: Path):
    target = tmp_path / "new" / "textfile" / "backup-critical.prom"
    plan = {"textfile_path": str(target), "policy": "critical"}

    backup_runner.write_metrics(plan, time.monotonic())

    assert target.is_file()
    assert stat.S_IMODE(target.parent.stat().st_mode) == 0o755
    assert stat.S_IMODE(target.stat().st_mode) == 0o644


@pytest.mark.parametrize("path", ["/run/backup", "/var/run/backup"])
def test_validate_staging_root_accepts_dedicated_paths(path: str):
    resolved = backup_runner.validate_staging_root(path)
    assert resolved.is_relative_to(Path("/run")) or resolved.is_relative_to(
        Path("/var/run")
    )


@pytest.mark.parametrize("path", ["/", "/var", "/run", "/tmp/backup", "run/backup"])
def test_validate_staging_root_rejects_unsafe_paths(path: str):
    with pytest.raises(RuntimeError, match="staging root"):
        backup_runner.validate_staging_root(path)


def test_prune_stale_removes_children_and_keeps_lock(tmp_path: Path):
    root = tmp_path / "stage"
    root.mkdir()
    (root / "lock").write_text("", encoding="utf-8")
    (root / "dir").mkdir()
    (root / "dir" / "file").write_text("x", encoding="utf-8")
    (root / "file").write_text("x", encoding="utf-8")

    backup_runner.prune_stale(root)

    assert sorted(path.name for path in root.iterdir()) == ["lock"]


def test_signal_handler_requests_clean_exit():
    old_term = signal.getsignal(signal.SIGTERM)
    old_int = signal.getsignal(signal.SIGINT)
    backup_runner.install_signal_handlers()
    try:
        with pytest.raises(SystemExit) as exc:
            os.kill(os.getpid(), signal.SIGTERM)
        assert exc.value.code == 128 + signal.SIGTERM
    finally:
        signal.signal(signal.SIGTERM, old_term)
        signal.signal(signal.SIGINT, old_int)
