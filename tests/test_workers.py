import shutil

import pytest

from lab import pipeline, results, store, workers


@pytest.fixture
def adapters(tmp_path, monkeypatch):
    for name, files in {
        "kasper": [
            "assets.json",
            "worker.py",
            "probabilities.py",
            "requirements.txt",
            "options.json",
        ],
        "transkun": ["assets.json", "worker.py", "uv.lock", "options.json"],
    }.items():
        target = tmp_path / "adapters" / name
        target.mkdir(parents=True)
        for file in files:
            shutil.copyfile(workers.ROOT / "adapters" / name / file, target / file)
    monkeypatch.setattr(workers, "ROOT", tmp_path)
    return tmp_path / "adapters"


def test_stage_boundaries(adapters):
    for model in ("kasper", "transkun"):
        base = adapters / model
        before = workers.stages(model)
        for file in ("verify.py", "setup.sh", "install.py", "smoke.py", "README.md"):
            (base / file).write_text("tooling only")
        options = store.load(base / "options.json")
        store.save(base / "options.json", options | {"description": "new help"})
        assert workers.stages(model) == before
        (base / "worker.py").write_text("new worker")
        after = workers.stages(model)
        assert after != before
        if model == "kasper":
            assert after["inference"] == before["inference"]
            assert after["decoder"] != before["decoder"]
            (base / "probabilities.py").write_text("new preprocessing")
            assert workers.stages(model)["inference"] != after["inference"]
        else:
            assert after["inference"] != before["inference"]
            assert workers.stages(model, {"checkpoint": "aug"}) != after
        assets = store.load(base / "assets.json")
        saved = workers.stages(model)
        store.save(base / "assets.json", assets | {"commit": "changed"})
        assert workers.stages(model)["inference"] != saved["inference"]


def test_revision_and_assets_fail_privately(adapters, monkeypatch):
    for model in ("kasper", "transkun"):
        with pytest.raises(workers.WorkerError, match="checkpoint") as error:
            workers.verify_weights(model)
        assert str(adapters) not in str(error.value)
        for head, status in [
            ("wrong", ""),
            (store.load(adapters / model / "assets.json")["commit"], "?? private"),
        ]:

            def git(args, head=head, status=status, **kwargs):
                return head if "rev-parse" in args else status

            monkeypatch.setattr(workers.subprocess, "check_output", git)
            with pytest.raises(workers.WorkerError, match="revision") as error:
                workers.verify_upstream(model)
            assert "private" not in str(error.value)


def test_worker_output_contract(tmp_path, monkeypatch):
    monkeypatch.setattr(store, "DATA", tmp_path)
    folder = tmp_path / "cache" / "prediction"
    folder.mkdir(parents=True)
    raw = {"config": {}, "notes": [], "version": "stub", "seconds": 0.1}
    path = folder / "raw.json"
    store.save(path, raw)
    store.save(
        folder / "profile.json",
        {"raw_digest": store.digest(raw), "cache_key": "prediction"},
    )
    assert pipeline._cached("prediction")["notes"] == []
    folder.rename(folder.with_name("swapped"))
    assert pipeline._cached("swapped") is None
    folder.with_name("swapped").rename(folder)
    store.save(path, raw | {"seconds": 0.2})
    assert pipeline._cached("prediction") is None
    for override in [
        {"config": None},
        {"version": ""},
        {"seconds": -1},
        {"id": "bad"},
        {"seconds": True},
        {"notes": [{}]},
    ]:
        store.save(path, raw | override)
        assert not pipeline.valid_output(results.read_predictions(path))


def test_renderer_independent_of_worker_and_sample_tooling(tmp_path, monkeypatch):
    folder = tmp_path / "lab"
    folder.mkdir()
    (folder / "audio.py").write_text("synth")
    store.save(folder / "samples.json", {"salamander/21.mp3": "one"})
    monkeypatch.setattr(results, "ROOT", tmp_path)
    before = results._renderer()
    (folder / "samples.py").write_text("new download mirror")
    assert results._renderer() == before
    store.save(folder / "samples.json", {"salamander/21.mp3": "other"})
    assert results._renderer() != before


def test_invalid_pin_is_local_to_one_adapter(adapters):
    (adapters / "kasper/assets.json").write_text("{}")
    with pytest.raises(workers.WorkerError, match="kasper adapter files"):
        workers.fingerprint_model("kasper")
    assert workers.fingerprint_model("transkun")
