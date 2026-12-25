#!/usr/bin/env python3
"""Convert Parquet files (or a Hugging Face dataset) to JSON Lines on stdout.

Used by eval/bin/fetch-dataset.sh. Run it with `python3 -I` because it reads downloaded files.

  parquet2jsonl.py FILE.parquet [FILE.parquet ...]
  parquet2jsonl.py --hf ORG/NAME --config CONFIG --split SPLIT     (needs `datasets`)

Readers tried in order: pyarrow, duckdb, pandas. Values that JSON cannot hold (timestamps,
numpy scalars, bytes) are written with str().
"""
import json
import sys


def _default(value):
    if hasattr(value, "tolist"):
        return value.tolist()
    if isinstance(value, (bytes, bytearray)):
        return value.decode("utf-8", "replace")
    return str(value)


def _emit(row):
    sys.stdout.write(json.dumps(row, ensure_ascii=False, default=_default) + "\n")


def _rows_pyarrow(path):
    import pyarrow.parquet as pq  # noqa: PLC0415

    table = pq.read_table(path)
    for batch in table.to_batches():
        yield from batch.to_pylist()


def _rows_duckdb(path):
    import duckdb  # noqa: PLC0415

    rel = duckdb.sql("SELECT * FROM read_parquet(?)", params=[path])
    cols = rel.columns
    for rec in rel.fetchall():
        yield dict(zip(cols, rec))


def _rows_pandas(path):
    import pandas  # noqa: PLC0415

    frame = pandas.read_parquet(path)
    yield from frame.to_dict(orient="records")


def convert_parquet(paths):
    readers = (_rows_pyarrow, _rows_duckdb, _rows_pandas)
    for path in paths:
        last_error = None
        for reader in readers:
            try:
                for row in reader(path):
                    _emit(row)
                last_error = None
                break
            except ImportError as err:
                last_error = err
                continue
        if last_error is not None:
            sys.exit(
                "parquet2jsonl: no Parquet reader available (pip install pyarrow, or duckdb, "
                "or pandas+pyarrow; see eval/requirements.txt): %s" % last_error
            )


def convert_hf(name, config, split):
    try:
        import datasets  # noqa: PLC0415
    except ImportError:
        sys.exit("parquet2jsonl: `datasets` is not installed (pip install -r eval/requirements.txt)")
    kwargs = {"split": split}
    ds = datasets.load_dataset(name, None if config in ("", "default") else config, **kwargs)
    for row in ds:
        _emit(row)


def main(argv):
    if not argv or argv[0] in ("-h", "--help"):
        sys.stdout.write(__doc__)
        return 0
    if argv[0] == "--hf":
        opts = {"--hf": None, "--config": "default", "--split": "test"}
        it = iter(argv)
        for key in it:
            if key not in opts:
                sys.exit("parquet2jsonl: unknown option %s" % key)
            opts[key] = next(it, None)
        convert_hf(opts["--hf"], opts["--config"], opts["--split"])
        return 0
    convert_parquet(argv)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
