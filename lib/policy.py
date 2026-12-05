#!/usr/bin/env python3
"""Check a change against the project's 007.policy.yaml (#7).

  policy.py check <repo> <base> <head>

Reads the policy as it is at <base>, never from the change itself: an agent that edits
the policy must not be able to switch off the rule it is about to break, so any change
to the policy file is a match of its own. Prints a JSON object:

  {"matches": [{"id", "message", "on_match", "evidence"}, ...]}   exit 0
  {"error": "..."}                                                exit 3

An error means the policy exists but could not be read or applied; the caller must
treat that as a match (fail closed), never as "no rules".

Rule fields (any matching criterion matches the rule):
  id         required
  detect     a built-in detector: schema_ddl
  paths      regexes tested against each changed path
  pattern    a regex tested against each added line
  on_match   what M does; needs-owner-approval (the default) drafts and labels the PR
  message    shown in the PR

Standard library only. PyYAML is used when present; otherwise a small reader handles
the subset documented in 007.policy.yaml.example. Anything outside it is an error.
"""
import json
import re
import subprocess
import sys

POLICY = "007.policy.yaml"

DDL = re.compile(r"\b(CREATE|ALTER|DROP)\s+(OR\s+REPLACE\s+)?(TABLE|INDEX|UNIQUE\s+INDEX|SCHEMA|VIEW|"
                 r"MATERIALIZED\s+VIEW|TYPE|EXTENSION|DATABASE|FUNCTION|TRIGGER|SEQUENCE)\b", re.I)
DDL_PATH = re.compile(r"(^|/)(migrations?|alembic)/|\.sql$", re.I)


class PolicyError(Exception):
    pass


def git(repo, *args):
    r = subprocess.run(["git", "-C", repo, *args], capture_output=True, text=True)
    if r.returncode != 0:
        raise PolicyError(f"git {' '.join(args)}: {r.stderr.strip()}")
    return r.stdout


def scalar(v):
    v = v.strip()
    if len(v) >= 2 and v[0] == v[-1] and v[0] in "'\"":
        inner = v[1:-1]
        return inner.replace("''", "'") if v[0] == "'" else bytes(inner, "utf-8").decode("unicode_escape")
    if v.startswith("[") and v.endswith("]"):
        return [scalar(x) for x in split_flow(v[1:-1])]
    return v


def split_flow(s):
    out, cur, q = [], "", None
    for ch in s:
        if q:
            cur += ch
            if ch == q:
                q = None
        elif ch in "'\"":
            q = ch
            cur += ch
        elif ch == ",":
            out.append(cur)
            cur = ""
        else:
            cur += ch
    if cur.strip():
        out.append(cur)
    return [x for x in (y.strip() for y in out) if x]


def strip_comment(line):
    q = None
    for i, ch in enumerate(line):
        if q:
            if ch == q:
                q = None
        elif ch in "'\"":
            q = ch
        elif ch == "#" and (i == 0 or line[i - 1] in " \t"):
            return line[:i]
    return line


def mini_yaml(text):
    """The documented subset: a top-level `rules:` list of flat mappings whose values
    are scalars, flow lists, or block lists of scalars."""
    rules, rule, key_list = None, None, None
    for n, raw in enumerate(text.splitlines(), 1):
        line = strip_comment(raw).rstrip()
        if not line.strip():
            continue
        ind = len(line) - len(line.lstrip(" "))
        body = line.strip()
        if ind == 0:
            if body != "rules:":
                raise PolicyError(f"line {n}: expected 'rules:' at the top level")
            rules = []
            continue
        if rules is None:
            raise PolicyError(f"line {n}: content before 'rules:'")
        if body.startswith("- ") and (rule is None or ind <= rule_ind):
            rule, rule_ind, key_list = {}, ind, None
            rules.append(rule)
            body = body[2:].strip()
            ind += 2
        elif body.startswith("- ") and key_list is not None:
            rule[key_list].append(scalar(body[2:]))
            continue
        if rule is None:
            raise PolicyError(f"line {n}: expected a '- ' rule")
        m = re.match(r"([A-Za-z_][A-Za-z0-9_-]*):\s*(.*)$", body)
        if not m:
            raise PolicyError(f"line {n}: expected 'key: value'")
        k, v = m.group(1), m.group(2)
        if v == "":
            rule[k], key_list = [], k
        else:
            rule[k], key_list = scalar(v), None
    if rules is None:
        raise PolicyError("no 'rules:' list")
    return {"rules": rules}


def parse(text):
    try:
        import yaml  # noqa: PLC0415 — optional
        doc = yaml.safe_load(text)
    except ImportError:
        doc = mini_yaml(text)
    except Exception as e:  # yaml.YAMLError and friends
        raise PolicyError(f"invalid YAML: {e}")
    if not isinstance(doc, dict) or not isinstance(doc.get("rules"), list):
        raise PolicyError("expected a top-level 'rules:' list")
    rules = []
    for i, r in enumerate(doc["rules"], 1):
        if not isinstance(r, dict) or not r.get("id"):
            raise PolicyError(f"rule {i}: needs an 'id'")
        if not any(k in r for k in ("detect", "paths", "pattern")):
            raise PolicyError(f"rule {r['id']}: needs detect, paths or pattern")
        if r.get("detect") not in (None, "schema_ddl"):
            raise PolicyError(f"rule {r['id']}: unknown detector {r['detect']!r}")
        paths = r.get("paths") or []
        if isinstance(paths, str):
            paths = [paths]
        try:
            r["_paths"] = [re.compile(p) for p in paths]
            r["_pattern"] = re.compile(r["pattern"]) if r.get("pattern") else None
        except re.error as e:
            raise PolicyError(f"rule {r['id']}: bad regex: {e}")
        rules.append(r)
    return rules


def added_lines(diff):
    """(path, line) for every added line of a unified diff."""
    path = None
    for line in diff.splitlines():
        if line.startswith("+++ "):
            p = line[4:]
            path = p[2:] if p.startswith("b/") else (None if p == "/dev/null" else p)
        elif line.startswith("+") and not line.startswith("+++") and path:
            yield path, line[1:]


def check(repo, base, head):
    try:
        text = git(repo, "show", f"{base}:{POLICY}")
    except PolicyError:
        if POLICY in git(repo, "diff", "--name-only", base, head).split():
            return [{"id": "policy-file-changed", "on_match": "needs-owner-approval",
                     "message": f"This change adds {POLICY}; a new policy needs the owner's review.",
                     "evidence": POLICY}]
        return []  # no policy at base: nothing to enforce
    rules = parse(text)
    changed = [p for p in git(repo, "diff", "--name-only", base, head).splitlines() if p]
    added = list(added_lines(git(repo, "diff", "--unified=0", base, head)))
    matches = []
    if POLICY in changed:
        matches.append({"id": "policy-file-changed", "on_match": "needs-owner-approval",
                        "message": f"This change edits {POLICY}; the policy was applied as it is on the base branch.",
                        "evidence": POLICY})
    for r in rules:
        ev = None
        if r.get("detect") == "schema_ddl":
            ev = next((p for p in changed if DDL_PATH.search(p)), None) \
                or next((f"{p}: {l.strip()[:80]}" for p, l in added if DDL.search(l)), None)
        if not ev and r["_paths"]:
            ev = next((p for p in changed if any(rx.search(p) for rx in r["_paths"])), None)
        if not ev and r["_pattern"]:
            ev = next((f"{p}: {l.strip()[:80]}" for p, l in added if r["_pattern"].search(l)), None)
        if ev:
            matches.append({"id": r["id"], "on_match": r.get("on_match") or "needs-owner-approval",
                            "message": r.get("message") or f"Matched policy rule {r['id']}.",
                            "evidence": ev})
    return matches


if __name__ == "__main__":
    if len(sys.argv) != 5 or sys.argv[1] != "check":
        print(__doc__.strip(), file=sys.stderr)
        sys.exit(2)
    try:
        print(json.dumps({"matches": check(*sys.argv[2:5])}))
    except PolicyError as e:
        print(json.dumps({"error": str(e)}))
        sys.exit(3)
