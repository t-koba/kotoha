#!/usr/bin/env python3
"""Validate design contracts, Apple bundle metadata, and synthetic fixtures."""
from __future__ import annotations
import copy
import hashlib
import html as html_text
import json
import plistlib
import re
import shutil
import sqlite3
import subprocess
import sys
import tempfile
import unicodedata
from collections import defaultdict, deque
from pathlib import Path
from typing import Any, Callable

try:
    from jsonschema import Draft202012Validator, ValidationError
except ImportError as exc:
    raise SystemExit("Install the inspection dependency: python -m pip install jsonschema") from exc

ROOT = Path(__file__).resolve().parents[1]
RESULTS: list[dict[str, str]] = []

MAX_BYTE_COUNT = 2**63 - 1
BYTE_COUNT_COMMENT = "JSON整数構文のみ。JSON Schemaのintegerは0.0のような整数値の小数表記も受け付けるためスキーマ単体の検証では整数構文を強制できず、付属検査validate_modelとDart取り込みが非整数トークンを拒否するため検証者は両方を実行する。"
BYTE_COUNT_SENTENCE = "バイト数はJSON整数構文の符号付き64ビット整数（0から9223372036854775807）のみを受け付け、標準のJSON Schema検証だけでは不十分で、0.0・1.5・指数表記・範囲外はvalidate_specs.pyのvalidate_modelとDart取り込みの両方で拒否するため検証者は両方を実行する。"


def _unique_members(pairs: list[tuple[str, Any]]) -> dict[str, Any]:
    result: dict[str, Any] = {}
    for name, value in pairs:
        if name in result:
            raise ValueError("duplicate JSON member name")
        result[name] = value
    return result


def load(path: str | Path) -> Any:
    """Decode UTF-8 JSON and reject duplicate decoded names in each object."""
    text = (ROOT / path).read_text(encoding="utf-8")
    return json.loads(text, object_pairs_hook=_unique_members)


def require(condition: bool, detail: str) -> None:
    if not condition:
        raise ValueError(detail)


def require_byte_count(value: Any, minimum: int, context: str) -> None:
    """JSON Schema integer also accepts 0.0; require an exact JSON integer."""
    require(type(value) is int, f"{context}: exact JSON integer required")
    require(minimum <= value <= MAX_BYTE_COUNT, f"{context}: byte count out of range")


def check(name: str, action: Callable[[], Any], rejected: bool = False) -> None:
    try:
        action()
    except (ValueError, ValidationError, sqlite3.IntegrityError) as exc:
        if rejected:
            RESULTS.append({"name": name, "status": "pass", "case": "incompatible"})
            return
        raise RuntimeError(f"{name}: {exc}") from exc
    if rejected:
        raise RuntimeError(f"{name}: incompatible input was accepted")
    RESULTS.append({"name": name, "status": "pass", "case": "compatible"})


SCHEMAS = {name: load(f"specs/{name}.schema.json")
           for name in ("model_manifest", "mode_recipe", "engine_event")}


def structural(name: str, data: Any) -> None:
    Draft202012Validator(SCHEMAS[name]).validate(data)


def safe_path(value: str) -> str:
    require(bool(value) and not value.startswith(("/", "\\")), "relative path required")
    require(not re.match(r"^[A-Za-z]:", value), "drive path")
    require(not any(ord(c) < 32 or c in '\\<>:"|?*' for c in value), "path characters")
    parts = value.split("/")
    reserved = {"con", "prn", "aux", "nul", *(f"com{i}" for i in range(1, 10)), *(f"lpt{i}" for i in range(1, 10))}
    for part in parts:
        require(part not in ("", ".", "..") and not part.endswith((".", " ")), "path component")
        require(part.split(".")[0].casefold() not in reserved, "reserved path component")
    return unicodedata.normalize("NFC", value).casefold()


def validate_model(data: dict[str, Any]) -> None:
    structural("model_manifest", data)
    files = data["files"]
    resources = data["resources"]
    for index, item in enumerate(files):
        require_byte_count(item["size_bytes"], 1, f"files[{index}].size_bytes")
    require_byte_count(resources["storage_bytes"], 1, "resources.storage_bytes")
    require_byte_count(resources["peak_host_bytes"], 0, "resources.peak_host_bytes")
    require_byte_count(resources["peak_accelerator_bytes"], 0, "resources.peak_accelerator_bytes")
    keys = [safe_path(x["path"]) for x in files]
    require(len(keys) == len(set(keys)), "duplicate asset path")
    by_path = {x["path"]: x for x in files}
    require(sum(x["size_bytes"] for x in files) == data["resources"]["storage_bytes"], "storage total")
    coverage: set[str] = set()
    terms_ids: set[str] = set()
    for term in data["terms"]:
        require(term["id"] not in terms_ids, "duplicate terms")
        terms_ids.add(term["id"])
        asset = by_path.get(term["text_file"])
        require(asset is not None and asset["role"] == "terms", "terms file reference")
        require(asset["sha256"] == term["text_sha256"], "terms digest")
        require(set(term["covered_files"]) <= set(by_path), "terms coverage reference")
        coverage.update(term["covered_files"])
    require(coverage == set(by_path), "asset terms coverage")
    seen_caps: set[str] = set()
    required = set(data["executor"]["required_capabilities"])
    for task in data["tasks"]:
        cap = task["capability"]
        require(cap not in seen_caps, "duplicate task capability")
        require(cap in required, "task capability missing from executor")
        seen_caps.add(cap)
        langs = task["languages"]
        for side in ("source", "target"):
            tags = [x.casefold() for x in langs[side]]
            require(len(tags) == len(set(tags)), "duplicate language tag")
        pairs = set()
        for route in langs["routes"]:
            source, target = route["source"].casefold(), route["target"].casefold()
            require(source in {x.casefold() for x in langs["source"]}, "route source")
            require(target in {x.casefold() for x in langs["target"]}, "route target")
            require((source, target) not in pairs, "duplicate language route")
            pairs.add((source, target))
            if route["evidence"] == "evaluation":
                require(bool(route.get("evidence_ref")), "evaluation reference")
        if cap.startswith("translation."):
            require(bool(pairs), "translation routes required")


def validate_recipe(data: dict[str, Any], registry: dict[str, Any]) -> None:
    structural("mode_recipe", data)
    nodes = {n["id"]: n for n in data["nodes"]}
    require(len(nodes) == len(data["nodes"]), "duplicate node")
    required_permissions: set[str] = set()
    for node in nodes.values():
        entry = registry.get(node["operation"])
        require(entry is not None, "operation registration")
        for field in ("role", "inputs", "outputs"):
            require(node[field] == entry[field], f"registered {field}")
        require(set(node["required_capabilities"]) == set(entry["required_capabilities"]), "required capability contract")
        Draft202012Validator(entry["parameters_schema"]).validate(node["parameters"])
        required_permissions.update(entry["permissions"])
    require(set(data["permissions"]) == required_permissions, "permission scope")
    incoming: dict[tuple[str, str], int] = defaultdict(int)
    out: dict[str, list[str]] = defaultdict(list)
    reverse: dict[str, list[str]] = defaultdict(list)
    indegree = {k: 0 for k in nodes}
    for edge in data["edges"]:
        a, b = edge["from_node"], edge["to_node"]
        require(a in nodes and b in nodes, "edge endpoint")
        left = nodes[a]["outputs"].get(edge["from_port"])
        right = nodes[b]["inputs"].get(edge["to_port"])
        require(left is not None and right is not None and left == right, "port types")
        incoming[(b, edge["to_port"])] += 1
        require(incoming[(b, edge["to_port"])] == 1, "input cardinality")
        out[a].append(b)
        reverse[b].append(a)
        indegree[b] += 1
    for key, node in nodes.items():
        for port in node["inputs"]:
            require(incoming[(key, port)] == 1, "required input")
    queue = deque(k for k, d in indegree.items() if d == 0)
    processed = []
    while queue:
        key = queue.popleft()
        processed.append(key)
        for nxt in out[key]:
            indegree[nxt] -= 1
            if indegree[nxt] == 0:
                queue.append(nxt)
    require(len(processed) == len(nodes), "graph cycle")
    sources = {key for key, n in nodes.items() if n["role"] == "source"}
    sinks = {key for key, n in nodes.items() if n["role"] == "sink"}
    require(bool(sources) and bool(sinks), "source and sink")
    def reach(start: set[str], edges: dict[str, list[str]]) -> set[str]:
        found = set(start)
        pending = list(start)
        while pending:
            for nxt in edges[pending.pop()]:
                if nxt not in found:
                    found.add(nxt)
                    pending.append(nxt)
        return found
    require(reach(sources, out) == set(nodes), "reachable from source")
    require(reach(sinks, reverse) == set(nodes), "can reach output")


def validate_events(
    events: list[dict[str, Any]],
    expected_snapshots: dict[tuple[str, str], str] | None = None,
    accepted_prefix_length: int = 0,
) -> None:
    """Check current snapshots by (job_id, segment_id) for new corrections after the accepted prefix."""
    require(type(accepted_prefix_length) is int and 0 <= accepted_prefix_length <= len(events),
            "accepted event prefix")
    last_sequences: dict[tuple[str, str], int] = {}
    terminal_runs: set[tuple[str, str]] = set()
    correction_runs: set[tuple[str, str]] = set()
    latest_results: dict[tuple[str, str, str], tuple[str, str, int]] = {}
    seen: dict[tuple[str, str, int], str] = {}
    for event_index, event in enumerate(events):
        structural("engine_event", event)
        run = (event["job_id"], event["run_id"])
        sequence = event["sequence"]
        key = (*run, sequence)
        content = json.dumps(event, sort_keys=True, ensure_ascii=False)
        if key in seen:
            require(seen[key] == content, "event collision")
            continue
        require(run not in terminal_runs, "event after terminal")
        require(sequence > last_sequences.get(run, -1), "event order")
        kind = event["kind"]
        if run not in last_sequences and kind == "segment.corrected":
            correction_runs.add(run)
        if run in correction_runs:
            require(kind in {"segment.corrected", "job.terminal"}, "engine event in correction run")
        payload = event["payload"]
        if kind.startswith("segment."):
            job_segment = (event["job_id"], payload["segment_id"])
            snapshot = payload["input_snapshot"]
            point = (*job_segment, snapshot)
            if kind == "segment.partial":
                require(point not in latest_results, "partial after finalization")
            elif kind == "segment.committed":
                require(point not in latest_results, "duplicate commit")
                latest_results[point] = key
            else:
                if event_index >= accepted_prefix_length:
                    require(expected_snapshots is not None,
                            "current input snapshot context required")
                    require(expected_snapshots.get(job_segment) == snapshot, "current input snapshot")
                base = payload["base_result"]
                base_run = (base["job_id"], base["run_id"])
                require(latest_results.get(point) == (*base_run, base["sequence"]),
                        "correction without latest matching result")
                if base_run != run:
                    require(run in correction_runs and base_run in terminal_runs,
                            "cross-run correction requires a correction-only run and a terminal base run")
                latest_results[point] = key
        if kind == "job.progress":
            require(payload["processed"] <= payload["total"], "progress bound")
        if kind == "job.terminal":
            terminal_runs.add(run)
        last_sequences[run] = sequence
        seen[key] = content
    require(bool(last_sequences) and terminal_runs == last_sequences.keys(), "terminal per run")


def license_terms(
    expression: str, classifications: dict[str, str], policy: dict[str, Any]
) -> set[str] | None:
    allowed = set(policy["acceptable_code_categories"])
    excluded = set(policy["excluded_code_categories"])
    tokens = re.findall(r"\(|\)|[A-Za-z0-9.+-]+", expression)
    require("".join(tokens) == re.sub(r"\s+", "", expression), "license expression characters")
    pos = 0
    def atom() -> Any:
        nonlocal pos
        require(pos < len(tokens), "license expression operand")
        token = tokens[pos]
        pos += 1
        if token == "(":
            value = disjunction()
            require(pos < len(tokens) and tokens[pos] == ")", "license expression group")
            pos += 1
            return value
        require(token not in {"AND", "OR", "WITH", ")"}, "license identifier")
        if pos < len(tokens) and tokens[pos] == "WITH":
            pos += 1
            require(pos < len(tokens) and tokens[pos] not in {"AND", "OR", "WITH", "(", ")"}, "exception identifier")
            token += " WITH " + tokens[pos]
            pos += 1
        return ("license", token)
    def conjunction() -> Any:
        nonlocal pos
        value = atom()
        while pos < len(tokens) and tokens[pos] == "AND":
            pos += 1
            value = ("and", value, atom())
        return value
    def disjunction() -> Any:
        nonlocal pos
        value = conjunction()
        while pos < len(tokens) and tokens[pos] == "OR":
            pos += 1
            value = ("or", value, conjunction())
        return value
    tree = disjunction()
    require(pos == len(tokens), "license expression trailing token")
    def evaluate(node: Any) -> set[str] | None:
        if node[0] == "license":
            category = classifications.get(node[1])
            return {node[1]} if category in allowed and category not in excluded else None
        left, right = evaluate(node[1]), evaluate(node[2])
        if node[0] == "and":
            return left | right if left is not None and right is not None else None
        return left if left is not None else right
    return evaluate(tree)


def validate_license_fixture(expression: str) -> set[str]:
    # Synthetic test data only, not a product dependency inventory or evidence
    # of upstream terms. Real classifications require full upstream review.
    classifications = {
        "MIT": "permissive",
        "BSD-2-Clause": "permissive",
        "BSD-3-Clause": "permissive",
        "Apache-2.0": "permissive",
        "Apache-2.0 WITH LLVM-exception": "permissive",
        "ISC": "permissive",
        "WTFPL-2": "permissive",
        "CC0-1.0": "public-domain",
        "LicenseRef-Public-Domain": "public-domain",
        "GPL-3.0-only": "gpl-family",
        "AGPL-3.0-only": "gpl-family",
        "LGPL-2.1-only": "gpl-family",
        "LicenseRef-Paid-Commercial": "commercial-paid",
        "LicenseRef-Unclassified": "unknown",
    }
    policy = load("specs/dependency_policy.json")
    selected = license_terms(expression, classifications, policy)
    require(selected is not None, "license policy")
    return selected


def mutate(data: Any, fn: Callable[[Any], None]) -> Any:
    result = copy.deepcopy(data)
    fn(result)
    return result


def database_tests() -> None:
    db = sqlite3.connect(":memory:")
    db.executescript((ROOT / "specs/storage_schema.sql").read_text())
    check("SQL structure and references", lambda: require(not db.execute("PRAGMA foreign_key_check").fetchall(), "foreign key check"))
    db.execute("INSERT INTO projects VALUES (?,?,?,?,?,?,?)", ("p", "fixture", "saved", None, "{}", "now", "now"))
    db.execute("INSERT INTO projects VALUES (?,?,?,?,?,?,?)", ("other", "fixture", "saved", None, "{}", "now", "now"))
    check("SQL retention conditions", lambda: db.execute("INSERT INTO projects VALUES ('exp','x','expires',NULL,'{}','now','now')"), True)
    db.execute("INSERT INTO source_assets VALUES (?,?,?,?,?,?,?,?)", ("asset", "p", "a"*64, "text/plain", 1, None, None, "{}"))
    db.execute("INSERT INTO participants VALUES (?,?,?,?,?,?,?)", ("person", "p", "fixture", '["de","ar"]', "{}", None, None))
    check("SQL profile consent", lambda: db.execute("INSERT INTO participants VALUES ('bad','p','x','[]','{}','blob',NULL)"), True)
    check("SQL asset membership", lambda: db.execute("INSERT INTO segments VALUES ('bad','other','asset',0,'{}',NULL,'ready')"), True)
    check("SQL participant membership", lambda: db.execute("INSERT INTO segments VALUES ('bad','other',NULL,0,'{}','person','ready')"), True)
    db.execute("INSERT INTO segments VALUES ('seg','p','asset',0,'{}','person','ready')")
    db.execute("INSERT INTO segments VALUES ('seg-other','other',NULL,0,'{}',NULL,'ready')")
    snap = "b"*64
    db.execute("INSERT INTO segment_snapshots VALUES (?,?,?,?,?,?,?,?,?,?)", (snap, "seg", None, "c"*64, "fixture", "und", "[]", "input", "{}", "now"))
    check("SQL current snapshot", lambda: db.execute("INSERT INTO segment_heads VALUES (?,?)", ("seg", snap)))
    check("SQL snapshot membership", lambda: db.execute("INSERT INTO segment_heads VALUES (?,?)", ("seg-other", snap)), True)
    check("SQL parent membership", lambda: db.execute("INSERT INTO segment_snapshots VALUES (?,?,?,?,?,?,?,?,?,?)", ("d"*64, "seg-other", snap, "e"*64, "x", "und", "[]", "input", "{}", "now")), True)
    check("SQL translation input", lambda: db.execute("INSERT INTO translations VALUES ('t','absent','und','x',NULL,'confirmed',NULL,'{}','now')"), True)
    db.execute("INSERT INTO jobs VALUES ('job','p',NULL,'queued','x','{}',NULL,'now')")
    db.execute("INSERT INTO jobs VALUES ('child-job','other','job','queued','child','{}',NULL,'now')")
    db.execute("INSERT INTO job_runs VALUES ('job','run-a','succeeded','{}',NULL)")
    db.execute("INSERT INTO job_runs VALUES ('job','run-b','running','{}',NULL)")
    check("SQL concurrent run history", lambda: db.execute("INSERT INTO committed_events VALUES ('job','run-a',0,'{}')"))
    check("SQL event run reference", lambda: db.execute("INSERT INTO committed_events VALUES ('job','absent',0,'{}')"), True)
    check("SQL event uniqueness", lambda: db.execute("INSERT INTO committed_events VALUES ('job','run-a',0,'{}')"), True)
    db.commit()
    check("SQL project deletion", lambda: db.execute("DELETE FROM projects WHERE project_id='p'"))
    def verify_project_deletion() -> None:
        require(not db.execute("PRAGMA foreign_key_check").fetchall(), "foreign key integrity")
        require(
            db.execute("SELECT count(*) FROM committed_events").fetchone()[0] == 0,
            "job event cascade",
        )
        require(
            db.execute("SELECT count(*) FROM projects WHERE project_id='p'").fetchone()[0] == 0,
            "project deletion",
        )
        require(
            db.execute("SELECT count(*) FROM projects WHERE project_id='other'").fetchone()[0] == 1,
            "unrelated project survives",
        )
        require(
            db.execute("SELECT project_id,parent_job_id FROM jobs WHERE job_id='child-job'").fetchone()
            == ("other", None),
            "cross-project child survives with detached parent",
        )

    check("SQL project cascade and parent detachment", verify_project_deletion)
    db.close()


def header_test(language: str, compiler: str, standard: str) -> None:
    tool = shutil.which(compiler)
    require(tool is not None, f"compiler required: {compiler}")
    suffix = ".c" if language == "C" else ".cpp"
    with tempfile.TemporaryDirectory() as tmp:
        source = Path(tmp) / ("contract"+suffix)
        source.write_text('#include "kotoha_api.h"\nint main(void) { kotoha_runtime_config c = {0}; c.struct_size = sizeof(c); return c.struct_size == 0; }\n')
        result = subprocess.run([tool, f"-std={standard}", "-Wall", "-Wextra", "-Werror", "-Wno-missing-field-initializers", "-fsyntax-only", "-I", str(ROOT/"specs"), str(source)], capture_output=True, text=True, timeout=30)
        require(result.returncode == 0, result.stderr)


def validate_apple_bundle_metadata() -> None:
    l10n = ROOT.parent / "lib/l10n"
    locale_values = [
        json.loads(path.read_text(encoding="utf-8"))["@@locale"]
        for path in l10n.glob("app_*.arb")
    ]
    require(bool(locale_values) and len(locale_values) == len(set(locale_values)), "unique ARB locales")
    locales = set(locale_values)
    for platform in ("ios", "macos"):
        info_path = ROOT.parent / platform / "Runner/Info.plist"
        info = plistlib.loads(info_path.read_bytes())
        require(info.get("CFBundleName") == "Kotoha", f"{platform} bundle name")
        require(info.get("CFBundleDisplayName") == "Kotoha", f"{platform} display name")
        require(locales <= set(info.get("CFBundleLocalizations", [])), f"{platform} bundle locales")
        project = (ROOT.parent / platform / "Runner.xcodeproj/project.pbxproj").read_text(encoding="utf-8")
        match = re.search(r"\bknownRegions\s*=\s*\((.*?)\);", project, re.DOTALL)
        require(match is not None, f"{platform} known regions")
        regions = set(re.findall(r"\b[A-Za-z][A-Za-z0-9-]*\b", match.group(1)))
        require(locales <= regions and "Base" in regions, f"{platform} project locales")



def acceptance_matrix_rows(markdown: str, html: str) -> tuple[list[tuple[str, ...]], list[tuple[str, ...]]]:
    """Return ordered Markdown rows and rendered HTML rows of the acceptance matrix."""
    cross_cutting = markdown.split("## 横断する受入項目", 1)[1].splitlines()
    expected: list[tuple[str, ...]] = []
    for line in markdown.splitlines():
        if not line.startswith("| "):
            continue
        cells = tuple(cell.strip() for cell in line.strip().strip("|").split("|"))
        if not cells or (re.fullmatch(r"F\d{2}", cells[0]) is None
                         and line not in cross_cutting):
            continue
        if cells[0] in {"ID", "項目"} or all(re.fullmatch(r":?-+:?", cell) for cell in cells):
            continue
        expected.append(cells)

    visible = re.sub(r"<!--.*?-->", "", html, flags=re.DOTALL)
    section = visible.split("<details><summary>受入マトリクス</summary>", 1)[1]
    section = section.split("</details>", 1)[0]
    rendered: list[tuple[str, ...]] = []
    for row in re.findall(r"<tr\b[^>]*>(.*?)</tr>", section, flags=re.DOTALL):
        cells = tuple(
            html_text.unescape(re.sub(r"<[^>]+>", "", cell)).strip()
            for cell in re.findall(r"<td\b[^>]*>(.*?)</td>", row, flags=re.DOTALL)
        )
        if cells:
            rendered.append(cells)
    return expected, rendered


def validate_html_acceptance_mirror() -> None:
    """Keep the HTML viewing mirror of the acceptance matrix in sync."""
    html = (ROOT / "kotoha_design.html").read_text(encoding="utf-8")
    acceptance = (ROOT / "appendices/acceptance_matrix.md").read_text(encoding="utf-8")
    expected, rendered = acceptance_matrix_rows(acceptance, html)
    require(len(expected) == len(rendered),
            f"HTML mirror row count: expected {len(expected)}, rendered {len(rendered)}")
    for index, (source, mirror) in enumerate(zip(expected, rendered)):
        require(source == mirror, f"HTML mirror row {index}: {source[0]}")


def validate_html_acceptance_mirror_drift() -> None:
    """Reject hidden rows and rows whose cells no longer match the source."""
    markdown = (
        "| ID | 機能 | 操作・条件 | 確認する証拠 |\n"
        "|---|---|---|---|\n"
        "| F99 | 試験機能 | 条件 | 証拠 |\n"
        "\n## 横断する受入項目\n\n"
        "| 項目 | 適用する確認 |\n|---|---|\n| 多言語 | 書字方向 |\n"
    )
    row = "<tr><td>F99</td><td>試験機能</td><td>条件</td><td>証拠</td></tr>"
    cross_row = "<tr><td>多言語</td><td>書字方向</td></tr>"
    visible = (
        "<details><summary>受入マトリクス</summary><table><thead><tr>"
        "<th>ID</th><th>機能</th><th>操作・条件</th><th>確認する証拠</th>"
        "</tr></thead><tbody>" + row + cross_row +
        "</tbody></table></details>"
    )
    hidden = visible.replace(cross_row, "<!-- " + cross_row + " -->")
    shortened = visible.replace(
        row, "<tr><td>F99</td><td>試験機能</td><td>条件</td></tr>",
    )
    entity_encoded = visible.replace(row, row.replace("証拠", "&#35388;&#25312;"))
    prose_only = visible.replace(
        row, "<p>F99</p><p>試験機能</p><p>条件</p><p>証拠</p>",
    )
    missing_section = visible.replace(
        "<details><summary>受入マトリクス</summary>",
        "<details><summary>other</summary>",
    )
    expected, rendered = acceptance_matrix_rows(markdown, visible)
    require(rendered == expected, "acceptance mirror baseline does not match")
    encoded_expected, encoded_rendered = acceptance_matrix_rows(markdown, entity_encoded)
    require(encoded_rendered == encoded_expected,
            "entity-encoded matching cells were not decoded")
    for html in (hidden, shortened, prose_only):
        expected, rendered = acceptance_matrix_rows(markdown, html)
        require(rendered != expected, "acceptance mirror drift was not detected")
    try:
        acceptance_matrix_rows(markdown, missing_section)
    except IndexError:
        return
    raise RuntimeError("acceptance mirror missing section was not rejected")


LANGUAGE_TAG_DESCRIPTION = "BCP 47 §2.1の構造と重複 variant/singleton を検査した言語タグ。レジストリによる登録情報・正規形の照合は行わない。"
ENGINE_EVENT_LANGUAGE_DESCRIPTION = "この pattern は粗い文字列形状のみを検査する。イベント境界の実装時には言語アダプターが共有 LanguageTag.parse で BCP 47 §2.1 の構造と重複 variant/singleton を検査する契約だが、現在その境界はなく、付属検査も検査しない。登録情報・正規形は照合しない。"
LANGUAGE_TAG_CLAIM = "正規形の言語タグ。実行時にBCP 47の構文・登録情報と照合する。"
LANGUAGE_CONTRACT_SENTENCE = "言語タグのBCP 47構造検査（§2.1のABNF、重複 variant/singleton なし）は言語アダプターが担当する。登録情報と正規形の照合は日付付きIANAレジストリを同梱するまでは行わない。付属検査はフィールドの構文と参照整合を扱う。個別言語の翻訳品質は評価プロファイルで測定する。"


def validate_engine_event_language_contract() -> None:
    """Keep the engine-event language descriptions honest in schema and HTML."""
    payload = SCHEMAS["engine_event"]["allOf"][0]["then"]["properties"]["payload"]["properties"]
    descriptions = [payload["source_language"]["description"],
                    payload["outputs"]["items"]["properties"]["language"]["description"]]
    for description in descriptions:
        require(description == ENGINE_EVENT_LANGUAGE_DESCRIPTION, "engine language description")
        require(LANGUAGE_TAG_CLAIM not in description, "engine registry validation claim")
    dart_contract = (ROOT.parent / "lib/language_contract.dart").read_text(encoding="utf-8")
    dart_description = re.search(
        r"const String engineEventLanguageDescription\s*=\s*'([^']*)';",
        dart_contract,
    )
    require(dart_description is not None, "Dart engine language description constant")
    require(dart_description.group(1) == ENGINE_EVENT_LANGUAGE_DESCRIPTION,
            "Dart engine language description")
    html = (ROOT / "kotoha_design.html").read_text(encoding="utf-8")
    engine_html = html.split('<p class="filepath">specs/engine_event.schema.json</p>', 1)[1].split("</code></pre>", 1)[0]
    require(engine_html.count(f'"description": "{ENGINE_EVENT_LANGUAGE_DESCRIPTION}"') == 2,
            "HTML engine language descriptions")
    require(LANGUAGE_TAG_CLAIM not in engine_html, "HTML engine registry validation claim")


def validate_language_validation_contract() -> None:
    """Keep the model-manifest language contract honest across its three copies."""
    languages = SCHEMAS["model_manifest"]["properties"]["tasks"]["items"]["properties"]["languages"]["properties"]
    descriptions = [languages["source"]["items"]["description"], languages["target"]["items"]["description"],
                    languages["routes"]["items"]["properties"]["source"]["description"],
                    languages["routes"]["items"]["properties"]["target"]["description"]]
    for description in descriptions:
        require(description == LANGUAGE_TAG_DESCRIPTION, "model language description")
        require(not any(claim in description for claim in ("正規形の言語タグ", "構文・登録情報と照合する")),
                "registry validation claim")
    readme = (ROOT / "specs/README.md").read_text(encoding="utf-8")
    html = (ROOT / "kotoha_design.html").read_text(encoding="utf-8")
    model_html = html.split('<p class="filepath">specs/model_manifest.schema.json</p>', 1)[1].split("</code></pre>", 1)[0]
    require(model_html.count(f'"description": "{LANGUAGE_TAG_DESCRIPTION}"') == 4, "HTML model language descriptions")
    require(LANGUAGE_TAG_CLAIM not in model_html, "HTML model registry validation claim")
    require(readme.count(LANGUAGE_CONTRACT_SENTENCE) == 1, "specs README language contract")
    require(f"<p>{LANGUAGE_CONTRACT_SENTENCE}</p>" in html, "HTML README language contract")


def validate_schema_patterns_absolute_end() -> None:
    """Require every full-string schema pattern to reject a terminal LF."""
    patterns: set[str] = set()

    def collect(node: Any) -> None:
        if isinstance(node, dict):
            pattern = node.get("pattern")
            if isinstance(pattern, str):
                patterns.add(pattern)
            for value in node.values():
                collect(value)
        elif isinstance(node, list):
            for value in node:
                collect(value)

    for schema in SCHEMAS.values():
        collect(schema)
    require(bool(patterns), "schema patterns are present")
    samples = (
        (r"[\x20-\x2E", "weights.bin"),
        ("[a-f0-9]{64}", "a" * 64),
        ("[A-Za-z]{1,8}", "en-US"),
        ("[a-z][a-z0-9._-]*", "model"),
    )
    for pattern in patterns:
        require(pattern.startswith("^"), f"schema pattern starts at input: {pattern!r}")
        require(pattern.endswith(r"(?![\s\S])"),
                f"schema pattern asserts absolute end: {pattern!r}")
        candidates = [sample for fragment, sample in samples if fragment in pattern]
        require(len(candidates) == 1, f"representative sample for schema pattern: {pattern!r}")
        validator = Draft202012Validator({"type": "string", "pattern": pattern})
        validator.validate(candidates[0])
        try:
            validator.validate(candidates[0] + "\n")
        except ValidationError:
            continue
        raise ValueError(f"schema pattern accepted terminal LF: {pattern!r}")


def validate_model_path_printable_ascii_contract() -> None:
    """Keep the manifest path schema's printable-ASCII grammar explicit."""
    properties = SCHEMAS["model_manifest"]["properties"]
    path_schemas = [
        properties["files"]["items"]["properties"]["path"],
        properties["terms"]["items"]["properties"]["text_file"],
        properties["terms"]["items"]["properties"]["covered_files"]["items"],
    ]
    require(len({schema["pattern"] for schema in path_schemas}) == 1,
            "model path schema patterns")
    for path_schema in path_schemas:
        require("印字可能ASCII文字のみ" in path_schema["description"],
                "model path printable ASCII description")
        validator = Draft202012Validator(path_schema)
        for path in (
            "model.bin",
            "license/terms.txt",
            "/".join(["a" * 204] * 5),
            "a" * 255,
            "/".join(["a"] * 32),
        ):
            validator.validate(path)
        # A terminal newline can be accepted before `$`; require the schema
        # pattern to assert the actual end of the string.
        for path in (
            "bad" + chr(0x7f) + "name",
            "weights.bin\n",
            "bad" + chr(0x1f) + "name",
            "café.txt",
            "a" * 256,
            "a" * 1025,
            "/".join(["a"] * 33),
        ):
            try:
                validator.validate(path)
            except ValidationError:
                continue
            raise ValueError(f"model path schema accepted invalid path: {path!r}")


def validate_byte_count_contract() -> None:
    """Keep the byte-count schema, embedded copy and prose copies consistent."""
    properties = SCHEMAS["model_manifest"]["properties"]
    fields = [properties["files"]["items"]["properties"]["size_bytes"]]
    fields += [properties["resources"]["properties"][key] for key in
               ("storage_bytes", "peak_host_bytes", "peak_accelerator_bytes")]
    for field in fields:
        require(field["maximum"] == MAX_BYTE_COUNT, "byte count maximum")
        require(field["$comment"] == BYTE_COUNT_COMMENT, "byte count comment")
    html = (ROOT / "kotoha_design.html").read_text(encoding="utf-8")
    model_html = html.split('<p class="filepath">specs/model_manifest.schema.json</p>', 1)[1].split("</code></pre>", 1)[0]
    require(model_html.count(f'"maximum": {MAX_BYTE_COUNT}') == 4, "HTML byte count maximum")
    require(model_html.count(f'"$comment": "{BYTE_COUNT_COMMENT}"') == 4, "HTML byte count comments")
    readme = (ROOT / "specs/README.md").read_text(encoding="utf-8")
    require(readme.count(BYTE_COUNT_SENTENCE) == 1, "specs README byte count contract")
    require(f"<p>{BYTE_COUNT_SENTENCE}</p>" in html, "HTML byte count contract")


EMBEDDED_FILE_COPIES = frozenset({
    "specs/model_manifest.schema.json",
    "specs/mode_recipe.schema.json",
    "specs/engine_event.schema.json",
    "specs/dependency_policy.json",
    "specs/kotoha_api.h",
    "specs/storage_schema.sql",
    "specs/validate_specs.py",
    "examples/model_manifest.json",
    "examples/mode_recipe.json",
    "examples/engine_events.json",
    "examples/operation_registry.json",
    "appendices/validation_results.json",
})


def validate_html_embedded_contract_copies() -> None:
    """Require byte-exact HTML viewing copies for every labelled file block."""
    html = (ROOT / "kotoha_design.html").read_text(encoding="utf-8")
    found = set()
    for match in re.finditer(r'<p class="filepath">([^<]+)</p>', html):
        path = match.group(1)
        section = html[match.end():].split("</details>", 1)[0]
        if not section.lstrip().startswith("<pre><code>"):
            continue  # Prose and rendered tables are not file copies.
        require(path not in found, f"duplicate HTML embedded label: {path}")
        found.add(path)
        block = section.lstrip()[len("<pre><code>"):].split("</code></pre>", 1)[0]
        embedded = html_text.unescape(block)
        expected = (ROOT / path).read_text(encoding="utf-8")
        require(embedded == expected, f"HTML embedded copy drift: {path}")
    require(EMBEDDED_FILE_COPIES <= found,
            f"missing HTML embedded copies: {sorted(EMBEDDED_FILE_COPIES - found)}")


REPORT_CATEGORIES = (
    "JSON Schemaの構造",
    "モデル資産・許諾・言語経路",
    "モードと処理グラフ",
    "イベントの順序と整合",
    "依存の許諾条件",
    "保存構造・参照・削除",
    "C・C++のヘッダー読込み",
    "機能・契約の対応",
    "Appleのバンドル情報",
)
REPORT_LANGUAGE_NAMES = frozenset({
    "Unicode asset path",
    "Private language syntax",
    "Language validation contract",
    "Engine event language contract",
})
REPORT_FEATURE_NAMES = frozenset({
    "Feature traceability",
    "HTML acceptance mirror",
    "HTML acceptance mirror drift detection",
    "Byte count contract",
    "HTML embedded contract copies",
    "Locale parity",
    "Locale parity rejects token drift",
    "Locale parity rejects declaration drift",
    "Locale parity rejects metadata drift",
    "Locale parity rejects generated drift",
    "Contract identifiers",
    "HTML embedded markdown prose",
    "HTML design prose mirror",
    "Validation report consistency",
})


def report_category(name: str) -> str | None:
    """Classify a generated check name into the report's summary categories."""
    if name.startswith("Schema:"):
        return "JSON Schemaの構造"
    if name.startswith("Model ") or name in REPORT_LANGUAGE_NAMES:
        return "モデル資産・許諾・言語経路"
    if name.startswith("Mode "):
        return "モードと処理グラフ"
    if name.startswith("Events "):
        return "イベントの順序と整合"
    if name.startswith("License"):
        return "依存の許諾条件"
    if name.startswith("SQL "):
        return "保存構造・参照・削除"
    if name in ("C header", "C++ header"):
        return "C・C++のヘッダー読込み"
    if name in REPORT_FEATURE_NAMES:
        return "機能・契約の対応"
    if name == "Apple bundle metadata":
        return "Appleのバンドル情報"
    return None


def markdown_report_rows(text: str) -> list[tuple[str, int]]:
    rows = []
    for match in re.finditer(
        r"^\|\s*([^|]+?)\s*\|\s*(\d+)\s*\|\s*通過\s*\|$",
        text,
        flags=re.MULTILINE,
    ):
        rows.append((match.group(1).strip(), int(match.group(2))))
    return rows


def html_markdown_section(html: str, path: str) -> str:
    """Return one labelled markdown viewing section from the HTML mirror."""
    label = f'<p class="filepath">{path}</p>'
    require(html.count(label) == 1, f"HTML markdown label: {path}")
    return html.split(label, 1)[1].split("</details>", 1)[0]


def html_report_rows(html: str) -> list[tuple[str, int]]:
    section = html_markdown_section(html, "appendices/validation_report.md")
    rows = []
    for row in re.findall(r"<tr\b[^>]*>(.*?)</tr>", section, flags=re.DOTALL):
        cells = [
            html_text.unescape(re.sub(r"<[^>]+>", "", cell)).strip()
            for cell in re.findall(r"<td\b[^>]*>(.*?)</td>", row, flags=re.DOTALL)
        ]
        if len(cells) == 3 and cells[1].isdigit() and cells[2] == "通過":
            rows.append((cells[0], int(cells[1])))
    return rows


def plain_prose_line(text: str) -> str:
    """Remove inline markdown code and emphasis markers from one prose line."""
    return re.sub(r"`([^`]+)`", r"\1", text.replace("**", ""))


def markdown_prose(text: str) -> list[str]:
    """Normalized prose lines, excluding headings, tables and fenced commands."""
    prose = []
    fenced = False
    for line in text.splitlines():
        stripped = line.strip()
        if stripped.startswith("```"):
            fenced = not fenced
            continue
        if fenced or not stripped or stripped.startswith(("#", "|")):
            continue
        prose.append(plain_prose_line(stripped))
    return prose


def html_prose(section: str) -> list[str]:
    return [
        html_text.unescape(re.sub(r"<[^>]+>", "", match)).strip()
        for match in re.findall(r"<p\b[^>]*>(.*?)</p>", section, flags=re.DOTALL)
    ]


def main_markdown_prose(text: str) -> list[str]:
    """Main-body prose paragraphs, with hard line breaks joined and lists excluded."""
    lines = text.splitlines()
    prose: list[str] = []
    fenced = False
    index = 0
    while index < len(lines):
        line = lines[index]
        stripped = line.strip()
        if stripped.startswith("```"):
            fenced = not fenced
            index += 1
            continue
        if fenced or not stripped or stripped.startswith(("#", "|")) or re.match(r"^[-*+] ", stripped):
            index += 1
            continue
        parts = [plain_prose_line(stripped)]
        while index + 1 < len(lines) and line.endswith("  ") and lines[index + 1].strip():
            index += 1
            line = lines[index]
            parts.append(plain_prose_line(line.strip()))
        prose.append("\n".join(parts))
        index += 1
    return prose


def main_html_prose(html: str) -> list[str]:
    require(html.count("<h1>ことは 設計書</h1>") == 1, "HTML design title")
    require(html.count('<section id="appendix">') == 1, "HTML appendix boundary")
    section = html.split("<h1>ことは 設計書</h1>", 1)[1].split('<section id="appendix">', 1)[0]
    return html_prose(re.sub(r"<br\s*/?>\s*", "\n", section))


def validate_html_design_prose_mirror() -> None:
    """Keep the HTML design document's main prose an exact mirror of the markdown."""
    expected = main_markdown_prose((ROOT / "kotoha_design.md").read_text(encoding="utf-8"))
    rendered = main_html_prose((ROOT / "kotoha_design.html").read_text(encoding="utf-8"))
    require(len(expected) == len(rendered),
            f"HTML main prose count: expected {len(expected)}, rendered {len(rendered)}")
    for index, (source, mirror) in enumerate(zip(expected, rendered)):
        require(source == mirror, f"HTML main prose paragraph {index}")


def validate_validation_report() -> None:
    """Keep the report summary and its HTML viewing copy in sync with results."""
    names = [item["name"] for item in RESULTS] + ["Validation report consistency"]
    counts = {category: 0 for category in REPORT_CATEGORIES}
    for name in names:
        category = report_category(name)
        require(category is not None, f"uncategorised check: {name}")
        counts[category] += 1
    expected = [(category, counts[category]) for category in REPORT_CATEGORIES]
    expected.append(("合計", len(names)))
    report = (ROOT / "appendices/validation_report.md").read_text(encoding="utf-8")
    require(markdown_report_rows(report) == expected, "validation report summary")
    html = (ROOT / "kotoha_design.html").read_text(encoding="utf-8")
    require(html_report_rows(html) == expected, "HTML embedded validation report")


RENDERED_MARKDOWN_LABELS = (
    "appendices/acceptance_matrix.md",
    "appendices/validation_report.md",
    "specs/README.md",
)


def validate_html_embedded_markdown_prose() -> None:
    """Keep every rendered markdown viewing copy in sync with its source."""
    html = (ROOT / "kotoha_design.html").read_text(encoding="utf-8")
    for path in RENDERED_MARKDOWN_LABELS:
        require(
            html_prose(html_markdown_section(html, path))
            == markdown_prose((ROOT / path).read_text(encoding="utf-8")),
            f"HTML embedded markdown prose drift: {path}",
        )


def locale_parity(
    english: dict[str, Any],
    japanese: dict[str, Any],
    generated: dict[str, set[str]],
) -> None:
    """Compare message tokens, metadata and declared placeholders across locales."""
    messages = lambda data: {key for key in data if not key.startswith("@")}
    metadata = lambda data: {
        key for key in data if key.startswith("@") and not key.startswith("@@")
    }
    tokens = lambda value: set(re.findall(r"\{\s*(\w+)", value))
    require(messages(english) == messages(japanese), "locale message keys")
    require(metadata(english) == metadata(japanese), "locale metadata keys")
    for name, declared in generated.items():
        require(messages(english) <= declared, f"generated locale messages: {name}")
    for key in messages(english):
        english_tokens = tokens(english[key]) if isinstance(english[key], str) else set()
        japanese_tokens = tokens(japanese[key]) if isinstance(japanese[key], str) else set()
        english_declared = english.get("@" + key, {}).get("placeholders", {})
        japanese_declared = japanese.get("@" + key, {}).get("placeholders", {})
        require(
            english_tokens == japanese_tokens == set(english_declared),
            f"locale message placeholders: {key}",
        )
        require(
            set(english_declared) == set(japanese_declared),
            f"locale declared placeholders: {key}",
        )
        for name, spec in english_declared.items():
            require(
                spec.get("type") == japanese_declared[name].get("type"),
                f"locale placeholder types: {key}.{name}",
            )


def locale_generated_messages() -> dict[str, set[str]]:
    l10n = ROOT.parent / "lib" / "l10n"
    generated = {}
    for name in ("app_localizations.dart", "app_localizations_en.dart", "app_localizations_ja.dart"):
        source = (l10n / name).read_text(encoding="utf-8")
        declared = set(re.findall(r"\bString get (\w+)\b", source))
        declared |= set(re.findall(r"\bString (\w+)\(", source))
        generated[name] = declared
    return generated


def validate_locale_parity() -> None:
    l10n = ROOT.parent / "lib" / "l10n"
    english = json.loads((l10n / "app_en.arb").read_text(encoding="utf-8"))
    japanese = json.loads((l10n / "app_ja.arb").read_text(encoding="utf-8"))
    locale_parity(english, japanese, locale_generated_messages())


def locale_parity_drift(case: str) -> None:
    """Reject synthetic locale drift so the parity gate cannot go silent."""
    l10n = ROOT.parent / "lib" / "l10n"
    english = json.loads((l10n / "app_en.arb").read_text(encoding="utf-8"))
    japanese = json.loads((l10n / "app_ja.arb").read_text(encoding="utf-8"))
    generated = locale_generated_messages()
    if case == "generated":
        generated["app_localizations_ja.dart"].discard("copyTranslationNumber")
    elif case == "token":
        japanese["copyTranslationNumber"] = japanese["copyTranslationNumber"].replace(
            "{number}", ""
        )
    elif case == "declaration":
        placeholders = japanese["@copyTranslationNumber"]["placeholders"]
        placeholders["index"] = placeholders.pop("number")
    elif case == "metadata":
        del japanese["@copyTranslationNumber"]
    else:
        raise ValueError(f"unknown drift case: {case}")
    locale_parity(english, japanese, generated)


def check_model_duplicate_member() -> None:
    with tempfile.TemporaryDirectory() as tmp:
        manifest = Path(tmp) / "model_manifest.json"
        manifest.write_text(r'{"id": "first", "\u0069d": "second"}', encoding="utf-8")
        raw = manifest.read_text(encoding="utf-8")
        require(json.loads(raw) == {"id": "second"}, "permissive JSON collapses duplicate id")
        check("Model duplicate decoded member name", lambda: load(manifest), rejected=True)


def event_tests(events: list[dict[str, Any]]) -> None:
    commit, terminal = events
    payload = commit["payload"]
    segment = payload["segment_id"]
    job = commit["job_id"]
    snapshots = {(job, segment): payload["input_snapshot"]}
    next_snapshot = "0" * 64

    def correction(base: dict[str, Any], run_id: str, sequence: int, text: str) -> dict[str, Any]:
        return base | {
            "run_id": run_id, "sequence": sequence, "kind": "segment.corrected",
            "payload": base["payload"] | {
                "base_result": {field: base[field] for field in ("job_id", "run_id", "sequence")},
                "outputs": [{"language": "ja", "text": text, "result_ref": "result-example"}],
            },
        }

    check("Events fixture", lambda: validate_events(events))
    check("Events idempotent replay", lambda: validate_events([*events, commit, terminal]))

    def verify_current_input_correction() -> None:
        # Both jobs start at snapshot A with the same segment label; only job B advances.
        job_b = "job-b"
        commit_b = commit | {"job_id": job_b}
        terminal_b = terminal | {"job_id": job_b}
        initial = [*events, commit_b, terminal_b]
        validate_events(initial)
        original = snapshots | {(job_b, segment): payload["input_snapshot"]}
        early_edit = correction(commit_b, "run-early-edit", 0, "Job B edit at snapshot A")
        early_terminal = terminal_b | {"run_id": "run-early-edit", "sequence": 1}
        accepted = [*initial, early_edit, early_terminal]
        validate_events(accepted, original, accepted_prefix_length=len(initial))
        for invalid_prefix in (-1, len(accepted) + 1, True):
            try:
                validate_events(accepted, original, accepted_prefix_length=invalid_prefix)
            except ValueError as exc:
                require(str(exc) == "accepted event prefix", "invalid accepted prefix rejection")
            else:
                raise ValueError("invalid accepted prefix accepted")

        current_commit = commit_b | {
            "run_id": "run-current",
            "payload": payload | {"input_snapshot": next_snapshot},
        }
        advanced = [*accepted, current_commit, terminal_b | {"run_id": "run-current"}]
        current = snapshots | {(job_b, segment): next_snapshot}
        validate_events(advanced, current, accepted_prefix_length=len(accepted))

        edit_run = "run-current-edit"
        edit_a = correction(commit, edit_run, 0, "Job A edit at snapshot A")
        edit_b = correction(current_commit, edit_run, 0, "Job B edit at snapshot B")
        edited = [*advanced, edit_a, terminal | {"run_id": edit_run},
                  edit_b, terminal_b | {"run_id": edit_run}]
        validate_events(edited, current, accepted_prefix_length=len(advanced))
        validate_events([*edited, early_edit, early_terminal], current, accepted_prefix_length=len(edited))

        stale_edit = correction(early_edit, "run-stale-edit", 0, "Superseded job B snapshot edit")
        stale_terminal = terminal_b | {"run_id": "run-stale-edit", "sequence": 1}
        stale_history = [*edited, stale_edit, stale_terminal]
        for context, expected_error in (
            (None, "current input snapshot context required"),
            (snapshots, "current input snapshot"),  # Job A cannot supply missing context for job B.
            (current, "current input snapshot"),
        ):
            try:
                validate_events(stale_history, context, accepted_prefix_length=len(edited))
            except ValueError as exc:
                require(str(exc) == expected_error, "superseded correction rejection reason")
            else:
                raise ValueError("superseded correction accepted")

    check("Events correction context at acceptance", verify_current_input_correction)
    check("Events missing terminal", lambda: validate_events([commit]), True)
    collision = commit | {"payload": payload | {"source_text": "changed"}}
    check("Events sequence collision", lambda: validate_events([commit, collision, terminal]), True)

    partial = commit | {"kind": "segment.partial", "payload": payload | {"source_text": "Syn"}}
    replacement = partial | {"sequence": 1, "payload": payload | {"source_text": "Synthetic"}}
    term = terminal | {"sequence": 3}
    check("Events partials before first commit", lambda: validate_events(
        [partial, replacement, commit | {"sequence": 2}, term]))
    check("Events partial after commit", lambda: validate_events([commit, partial | {"sequence": 1}, term]), True)
    check("Events second commit", lambda: validate_events([commit, commit | {"sequence": 1}, term]), True)
    on_run = correction(commit, commit["run_id"], 2, "User correction")
    check("Events correction before terminal", lambda: validate_events([commit, on_run, term], snapshots))
    check("Events same-run correction after terminal", lambda: validate_events([*events, on_run], snapshots), True)

    edit_run = "run-edit"
    retry = commit | {"run_id": edit_run}
    edit_term = terminal | {"run_id": edit_run, "sequence": 3}
    check("Events duplicate commit across runs", lambda: validate_events([*events, retry, edit_term]), True)
    check("Events partial after finalization across runs", lambda: validate_events(
        [*events, retry | {"kind": "segment.partial"}, edit_term]), True)
    edit = correction(commit, edit_run, 0, "First edit")
    chained = correction(edit, edit_run, 1, "Second edit")
    other_payload = payload | {"segment_id": "segment-other"}
    other_commit = commit | {"sequence": 1, "payload": other_payload}
    other_edit = correction(other_commit, edit_run, 2, "Other segment edit")
    next_edit = correction(chained, "run-next-edit", 0, "Later edit")
    next_term = terminal | {"run_id": next_edit["run_id"]}
    check("Events edit completed result", lambda: validate_events(
        [commit, other_commit, term, edit, chained, edit, other_edit, edit_term, next_edit, next_term],
        snapshots | {(job, other_payload["segment_id"]): other_payload["input_snapshot"]}))
    missing = edit | {"payload": {k: v for k, v in edit["payload"].items() if k != "base_result"}}
    check("Events correction requires base result", lambda: structural("engine_event", missing), True)
    extra = edit["payload"]["base_result"] | {"kind": "segment.committed"}
    check("Events correction base is an exact event reference", lambda: structural(
        "engine_event", edit | {"payload": edit["payload"] | {"base_result": extra}}), True)
    check("Events correction without commit", lambda: validate_events([edit, edit_term], snapshots), True)
    stale = correction(commit, edit_run, 2, "Stale edit")
    check("Events correction must reference latest result", lambda: validate_events(
        [*events, edit, chained, stale, edit_term], snapshots), True)
    changed = edit | {"payload": edit["payload"] | {"input_snapshot": next_snapshot}}
    check("Events changed snapshot needs its own commit", lambda: validate_events(
        [*events, changed, edit_term], {(job, segment): next_snapshot}), True)
    fresh_commit = retry | {"payload": payload | {"input_snapshot": next_snapshot}}
    check("Events new snapshot can be committed and corrected", lambda: validate_events(
        [*events, fresh_commit, correction(fresh_commit, edit_run, 1, "New snapshot edit"), edit_term],
        {(job, segment): next_snapshot}))
    check("Events edit requires a terminal base run", lambda: validate_events(
        [commit, edit, terminal, edit_term], snapshots), True)

    progress = retry | {"kind": "job.progress", "payload": {"processed": 1, "total": 1, "unit": "segment"}}
    warning = retry | {"kind": "job.warning", "payload": {"code": "warning", "message_key": "warning", "retryable": True}}
    other_segment = retry | {"payload": other_payload}
    for engine_event in (other_segment, other_segment | {"kind": "segment.partial"}, progress, warning):
        check(f"Events correction run rejects {engine_event['kind']}", lambda: validate_events(
            [*events, edit, engine_event | {"sequence": 1}, edit_term], snapshots), True)
    check("Events edit run must start with correction", lambda: validate_events(
        [*events, progress, edit | {"sequence": 1}, edit_term], snapshots), True)
    check("Events progress bound", lambda: validate_events(
        [progress | {"payload": progress["payload"] | {"processed": 2}}, edit_term]), True)
    check("Events failure reason", lambda: validate_events(
        [commit, terminal | {"payload": terminal["payload"] | {"outcome": "failed"}}]), True)


def main() -> int:
    for name, schema in SCHEMAS.items():
        check(f"Schema: {name}", lambda schema=schema: Draft202012Validator.check_schema(schema))
    check("Schema: absolute-end pattern contract", validate_schema_patterns_absolute_end)
    model = load("examples/model_manifest.json")
    recipe = load("examples/mode_recipe.json")
    registry = load("examples/operation_registry.json")
    events = load("examples/engine_events.json")
    check("Model fixture", lambda: validate_model(model))
    check_model_duplicate_member()
    for title, fn in [
        ("Model extra executable field", lambda d: d.update(execute="command")),
        ("Model duplicate file", lambda d: d["files"].append(copy.deepcopy(d["files"][0]))),
        ("Model storage accounting", lambda d: d["resources"].update(storage_bytes=1)),
        ("Model traversal", lambda d: d["files"][0].update(path="../weights.bin")),
        ("Model absolute path", lambda d: d["files"][0].update(path="/weights.bin")),
        ("Model terms digest", lambda d: d["terms"][0].update(text_sha256="0"*64)),
        ("Model terms file", lambda d: d["terms"][0].update(text_file="missing.txt")),
        ("Model terms coverage", lambda d: d["terms"][0].update(covered_files=["terms.txt"])),
        ("Model source route", lambda d: d["tasks"][0]["languages"]["routes"][0].update(source="it")),
        ("Model target route", lambda d: d["tasks"][0]["languages"]["routes"][0].update(target="it")),
        ("Model route uniqueness", lambda d: d["tasks"][0]["languages"]["routes"].append(copy.deepcopy(d["tasks"][0]["languages"]["routes"][0]))),
        ("Model evaluation evidence", lambda d: d["tasks"][0]["languages"]["routes"][0].update(evidence="evaluation")),
        ("Model required capability", lambda d: d["executor"].update(required_capabilities=["other.capability"])),
        ("Model consent contract", lambda d: d["terms"][0].update(consent="implicit")),
    ]:
        check(title, lambda fn=fn: validate_model(mutate(model, fn)), True)
    byte_count_fields = [
        ("file size", lambda d, v: d["files"][0].update(size_bytes=v)),
        ("storage bytes", lambda d, v: d["resources"].update(storage_bytes=v)),
        ("host peak bytes", lambda d, v: d["resources"].update(peak_host_bytes=v)),
        ("accelerator peak bytes", lambda d, v: d["resources"].update(peak_accelerator_bytes=v)),
    ]
    for label, set_value in byte_count_fields:
        for value in (0.0, 1.5, 2**63):
            check(f"Model {label} {value}",
                  lambda set_value=set_value, value=value: validate_model(
                      mutate(model, lambda d, v=value: set_value(d, v))), True)
    check("Unicode asset path", lambda: safe_path("資料/語彙.dat"))
    check("Private language syntax", lambda: Draft202012Validator(SCHEMAS["model_manifest"]["properties"]["tasks"]["items"]["properties"]["languages"]["properties"]["source"]["items"]).validate("x-fixture"))
    check("Mode fixture", lambda: validate_recipe(recipe, registry))
    for title, fn in [
        ("Mode duplicate node", lambda d: d["nodes"].append(copy.deepcopy(d["nodes"][0]))),
        ("Mode endpoint", lambda d: d["edges"][0].update(to_node="absent")),
        ("Mode port", lambda d: d["edges"][0].update(to_port="absent")),
        ("Mode type contract", lambda d: d["nodes"][1]["inputs"].update(text="audio")),
        ("Mode input connection", lambda d: d["edges"].pop()),
        ("Mode operation registration", lambda d: d["nodes"][1].update(operation="remote.execute")),
        ("Mode parameter contract", lambda d: d["nodes"][1]["parameters"].update(script="command")),
        ("Mode permission scope", lambda d: d["permissions"].append("camera")),
        ("Mode local execution", lambda d: d.update(processing_location="remote")),
        ("Mode declared capability", lambda d: d["nodes"][1].update(required_capabilities=[])),
    ]:
        check(title, lambda fn=fn: validate_recipe(mutate(recipe, fn), registry), True)
    cyc_registry = copy.deepcopy(registry)
    cyc_registry["processing.pass"] = {"role":"processor","inputs":{"value":"text"},"outputs":{"value":"text"},"required_capabilities":[],"permissions":[],"parameters_schema":{"type":"object","maxProperties":0}}
    cyc = copy.deepcopy(recipe)
    cyc["nodes"] += [{"id": key,"operation":"processing.pass","role":"processor","inputs":{"value":"text"},"outputs":{"value":"text"},"required_capabilities":[],"parameters":{}} for key in ("a","b")]
    cyc["edges"] += [{"from_node":a,"from_port":"value","to_node":b,"to_port":"value"} for a,b in (("a","b"),("b","a"))]
    check("Mode cyclic subgraph", lambda: validate_recipe(cyc,cyc_registry), True)
    event_tests(events)
    for expr, selected in [
        ("MIT", {"MIT"}),
        ("BSD-2-Clause AND BSD-3-Clause", {"BSD-2-Clause", "BSD-3-Clause"}),
        ("MIT AND BSD-3-Clause", {"MIT", "BSD-3-Clause"}),
        ("MIT OR GPL-3.0-only", {"MIT"}),
        ("GPL-3.0-only OR MIT", {"MIT"}),
        ("MIT OR GPL-3.0-only AND Apache-2.0", {"MIT"}),
        ("(Apache-2.0 OR MIT) AND ISC", {"Apache-2.0", "ISC"}),
        ("Apache-2.0 WITH LLVM-exception", {"Apache-2.0 WITH LLVM-exception"}),
        ("WTFPL-2", {"WTFPL-2"}),
        ("CC0-1.0 AND LicenseRef-Public-Domain", {"CC0-1.0", "LicenseRef-Public-Domain"}),
        ("GPL-3.0-only OR LicenseRef-Public-Domain", {"LicenseRef-Public-Domain"}),
        ("(MIT AND GPL-3.0-only) OR (WTFPL-2 AND CC0-1.0)", {"WTFPL-2", "CC0-1.0"}),
    ]:
        check("License: " + expr, lambda expr=expr, selected=selected: require(
            validate_license_fixture(expr) == selected, "selected license terms"))
    for expr in [
        "GPL-3.0-only", "AGPL-3.0-only", "LGPL-2.1-only",
        "MIT AND GPL-3.0-only", "MIT AND AGPL-3.0-only", "MIT AND LGPL-2.1-only",
        "MIT AND (GPL-3.0-only OR LGPL-2.1-only)",
        "LicenseRef-Paid-Commercial", "MIT AND LicenseRef-Paid-Commercial",
        "LicenseRef-Unclassified", "MIT AND LicenseRef-Unclassified", "LicenseRef-Missing",
        "Apache-2.0 WITH Unknown-exception",
        "", "MIT OR", "AND MIT", "MIT; ISC", "(MIT OR ISC", "MIT ISC", "MIT WITH",
        "MIT OR (GPL-3.0-only AND)",
    ]:
        check("License condition: " + expr, lambda expr=expr: validate_license_fixture(expr), True)
    database_tests()
    check("C header", lambda: header_test("C","cc","c11"))
    check("C++ header", lambda: header_test("C++","c++","c++20"))
    doc=(ROOT/"kotoha_design.md").read_text()
    acceptance=(ROOT/"appendices/acceptance_matrix.md").read_text()
    ids=lambda text: set(re.findall(r"\bF\d{2}\b",text))
    expected={f"F{i:02}" for i in range(1,39)}
    check("Feature traceability",lambda: require(ids(doc)==ids(acceptance)==expected,"feature mapping"))
    check("HTML acceptance mirror", validate_html_acceptance_mirror)
    check("HTML acceptance mirror drift detection", validate_html_acceptance_mirror_drift)
    check("Language validation contract", validate_language_validation_contract)
    check("Model path printable ASCII contract", validate_model_path_printable_ascii_contract)
    check("Byte count contract", validate_byte_count_contract)
    check("HTML embedded contract copies", validate_html_embedded_contract_copies)
    check("Engine event language contract", validate_engine_event_language_contract)
    check("Locale parity", validate_locale_parity)
    check("Locale parity rejects token drift", lambda case="token": locale_parity_drift(case), True)
    check("Locale parity rejects declaration drift", lambda case="declaration": locale_parity_drift(case), True)
    check("Locale parity rejects metadata drift", lambda case="metadata": locale_parity_drift(case), True)
    check("Locale parity rejects generated drift", lambda case="generated": locale_parity_drift(case), True)
    check("Contract identifiers",lambda: require(all(re.fullmatch(r"urn:kotoha:[a-z-]+",s["$id"]) for s in SCHEMAS.values()),"contract names"))
    check("HTML embedded markdown prose", validate_html_embedded_markdown_prose)
    check("HTML design prose mirror", validate_html_design_prose_mirror)
    check("Apple bundle metadata", validate_apple_bundle_metadata)
    check("Validation report consistency", validate_validation_report)
    report={"checks":len(RESULTS),"passed":len(RESULTS),"results":RESULTS,"scope":"design_contracts_apple_bundle_metadata_and_synthetic_fixtures"}
    (ROOT/"appendices/validation_results.json").write_text(json.dumps(report,ensure_ascii=False,indent=2)+"\n")
    print(json.dumps({"checks":len(RESULTS),"passed":len(RESULTS)},ensure_ascii=False))
    return 0

if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except Exception as exc:
        print(f"Inspection failed: {exc}",file=sys.stderr)
        raise SystemExit(1)
