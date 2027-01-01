import os

from lab import api, store


def test_warm_recent_tracks_other_clients_and_deletions(tmp_path, monkeypatch):
    monkeypatch.setattr(store, "DATA", tmp_path)
    assert not api.recents()
    seed = {
        "kind": "real",
        "full_recording": True,
        "start": 0,
        "duration": 1,
        "name": "A",
    }
    clips = tmp_path / "clips"

    def add(ident, last):
        root = clips / ident
        root.mkdir(parents=True)
        store.save(root / "clip.json", seed | {"id": ident})
        store.save(root / "last_used.json", last)
        return root

    def ids():
        return [row["id"] for row in api.recents()]

    roots = [add(str(i), i) for i in range(11)]
    expected = [str(i) for i in range(10, 0, -1)]
    assert ids() == expected
    reads = []
    load = store.load
    with monkeypatch.context() as patch:
        patch.setattr(store, "load", lambda path: reads.append(path) or load(path))
        patch.setattr("lab.recordings.load", store.load)
        assert ids() == expected
        assert not reads

    # Existing out-of-view clip promoted from another client.
    store.save(roots[0] / "last_used.json", 20)
    assert ids() == ["0", *expected[:9]]
    path = roots[0] / "clip.json"
    stamp = path.stat().st_mtime_ns
    store.save(path, seed | {"id": "0", "name": "B"})
    os.utime(path, ns=(stamp, stamp))
    assert api.recents()[0]["name"] == "B"
    path.write_text("{")
    assert ids() == expected
    store.save(path, seed | {"id": "0"})
    (roots[0] / "last_used.json").write_text("0")
    assert ids() == expected
    (roots[0] / "last_used.json").unlink()
    assert ids()[0] == "0"
    path.unlink()
    assert ids() == expected
    add("other", 50)
    assert ids()[0] == "other"


def test_recent_tie_order(tmp_path, monkeypatch):
    monkeypatch.setattr(store, "DATA", tmp_path)
    for ident, stamp in [("a", 2), ("b", 1), ("c", 1)]:
        root = tmp_path / "clips" / ident
        root.mkdir(parents=True)
        path = root / "clip.json"
        store.save(
            path,
            {
                "id": ident,
                "name": "A",
                "start": 0,
                "duration": 1,
                "kind": "real",
                "full_recording": True,
            },
        )
        os.utime(path, (stamp, stamp))
        store.save(root / "last_used.json", 5)
    assert [row["id"] for row in api.recents()] == ["a", "c", "b"]
