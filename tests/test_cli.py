from __future__ import annotations

import contextlib
import datetime as dt
import fcntl
import http.server
import importlib.machinery
import importlib.util
import io
import json
import os
import plistlib
import socketserver
import sqlite3
import stat
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from pathlib import Path
from unittest import mock

REPO_ROOT = Path(__file__).resolve().parent.parent
CLI_PATH = REPO_ROOT / "cli" / "agy-acct"


def _load_cli_in_temp_home(tmp_home: str):
    os.environ["HOME"] = tmp_home
    os.environ["XDG_CONFIG_HOME"] = str(Path(tmp_home) / ".config")
    os.environ["XDG_CACHE_HOME"] = str(Path(tmp_home) / ".cache")
    os.environ.pop("AGY_ACCT_CONFIG", None)
    os.environ.pop("SSH_CONNECTION", None)
    os.environ.pop("SSH_TTY", None)
    loader = importlib.machinery.SourceFileLoader("agy_acct_test_mod", str(CLI_PATH))
    spec = importlib.util.spec_from_loader("agy_acct_test_mod", loader)
    assert spec is not None
    mod = importlib.util.module_from_spec(spec)
    loader.exec_module(mod)
    return mod


class TestAgyAcctCli(unittest.TestCase):
    def setUp(self) -> None:
        self._orig_env = os.environ.copy()
        self._tmp = tempfile.TemporaryDirectory(prefix="agy-acct-unit-")
        self.tmp_path = Path(self._tmp.name)
        self.mod = _load_cli_in_temp_home(self._tmp.name)

        # Strict isolation invariant checks
        self.assertEqual(str(Path.home()), self._tmp.name)
        for p in (
            self.mod.ACCOUNTS_DIR,
            self.mod.META_FILE,
            self.mod.SWITCH_LOCK_FILE,
            self.mod.ACTIVE_TOKEN_FILE,
            self.mod.APP2_TOKEN_FILE,
            self.mod.APP2_DAEMON_DIR,
            self.mod.CONVERSATIONS_DIR,
            self.mod.CLI_CONVERSATIONS_DIR,
            self.mod.config_file_path(),
            self.mod.launchd_kc_plist_path(),
            self.mod.quota_cache_path(),
            self.mod.stats_cache_path(),
            self.mod.remote_stats_cache_path(),
        ):
            self.assertTrue(
                str(p).startswith(self._tmp.name),
                f"Path leaked outside isolated temp HOME: {p}",
            )

    def tearDown(self) -> None:
        os.environ.clear()
        os.environ.update(self._orig_env)
        self._tmp.cleanup()

    def _seed_accounts(self) -> None:
        self.mod.ensure_accounts_dir()
        rows = [
            ("work", "work@example.com", "rt-work", "2026-11-13T02:08:22Z"),
            ("personal", "personal@example.com", "rt-personal", "2026-11-13T08:10:59+00:00"),
            ("backup", "backup@example.com", "rt-backup", None),
        ]
        meta = {}
        for alias, email, rt, ts in rows:
            self.mod.write_secret_json(
                self.mod.ACCOUNTS_DIR / f"{alias}.json",
                {"auth_method": "consumer", "id_token_email": email, "token": {"refresh_token": rt}},
            )
            if ts is not None:
                meta[alias] = {"email": email, "updated_at": ts}
        self.mod.save_meta(meta)

    def test_zero_config_defaults(self) -> None:
        self.assertFalse(self.mod.config_file_path().exists())
        self.assertEqual(self.mod.self_host(), "local")
        self.assertEqual(self.mod.load_hosts(None), ["local"])
        self.assertEqual(self.mod.configured_launchd_label(), "io.github.agy-acct.keychain")

    def test_scan_ssh_and_hosts_management(self) -> None:
        ssh_dir = self.tmp_path / ".ssh"
        ssh_dir.mkdir(parents=True)
        (ssh_dir / "config").write_text(
            "# comment\n"
            "Host *\n  ServerAliveInterval 60\n"
            "Host workstation dev-linux\n  User ubuntu\n"
            "Host *.internal !bastion\n  User ops\n"
            "Host buildbox\n  HostName 10.0.0.5\n",
            encoding="utf-8",
        )
        found = self.mod.parse_ssh_config_hosts()
        self.assertEqual(found, ["workstation", "dev-linux", "buildbox"])

        ns_add = type("A", (), {"hosts_cmd": "add", "name": "workstation", "ssh_target": "workstation-ssh", "alias": "ws,mac-ws"})()
        self.assertEqual(self.mod.cmd_hosts(ns_add), 0)
        self.assertEqual(self.mod.normalize_host("WS"), "workstation")
        self.assertEqual(self.mod.ssh_target_for("ws"), "workstation-ssh")
        self.assertIn("workstation", self.mod.load_hosts(None))

        with self.assertRaises(ValueError):
            self.mod.cmd_hosts(type("A", (), {"hosts_cmd": "rm", "name": "local"})())

        self.assertEqual(self.mod.cmd_hosts(type("A", (), {"hosts_cmd": "rm", "name": "workstation"})()), 0)
        self.assertNotIn("workstation", self.mod.load_hosts(None))

    def test_init_non_interactive(self) -> None:
        ns = type(
            "A",
            (),
            {
                "non_interactive": True,
                "self_host": "macbook",
                "hosts": "workstation,dev-linux",
                "launchd_label": "io.example.agy-acct.kc",
            },
        )()
        self.assertEqual(self.mod.cmd_init(ns), 0)
        cfg = self.mod.load_config()
        self.assertEqual(cfg["self_host"], "macbook")
        self.assertEqual(cfg["hosts"], ["macbook", "workstation", "dev-linux"])
        self.assertEqual(cfg["launchd_label"], "io.example.agy-acct.kc")
        self.assertEqual(self.mod.self_host(), "macbook")

    def test_list_and_json_markers(self) -> None:
        self._seed_accounts()
        active_exact = {"id_token_email": "work@example.com", "token": {"refresh_token": "rt-work"}}
        buf = io.StringIO()
        with mock.patch.object(self.mod, "read_active_credential", return_value=active_exact):
            with contextlib.redirect_stdout(buf):
                self.assertEqual(self.mod.cmd_list(type("A", (), {"json": False})()), 0)
        out = buf.getvalue()
        self.assertIn("UPDATED", out)
        self.assertIn("RT_HASH", out)
        self.assertNotIn("PLAN", out)
        self.assertNotIn("SOURCE", out)
        self.assertIn("*  work", out)

        buf_tilde = io.StringIO()
        active_diff_rt = {"id_token_email": "work@example.com", "token": {"refresh_token": "rt-other"}}
        with mock.patch.object(self.mod, "read_active_credential", return_value=active_diff_rt):
            with contextlib.redirect_stdout(buf_tilde):
                self.assertEqual(self.mod.cmd_list(type("A", (), {"json": True})()), 0)
        parsed = json.loads(buf_tilde.getvalue())
        by_alias = {x["alias"]: x for x in parsed}
        self.assertTrue(by_alias["work"]["active"])
        self.assertFalse(by_alias["work"]["active_exact"])
        self.assertRegex(by_alias["backup"]["updated_display"], r"^\d{4}-\d{2}-\d{2} \d{2}:\d{2}$")

    def test_set_assignment_parser(self) -> None:
        self._seed_accounts()
        cfg = self.mod.load_config()
        cfg["hosts"] = ["local", "workstation", "dev-linux"]
        cfg["host_aliases"] = {"mbp": "local"}
        self.mod.save_config(cfg)

        uni = self.mod._parse_set_assignments(["work"], None, ["local", "workstation"])
        self.assertEqual([(h, a[0]) for h, a in uni], [("local", "work"), ("workstation", "work")])

        mix = self.mod._parse_set_assignments(["mbp=work,dev-linux=personal"], "backup", ["local", "workstation", "dev-linux"])
        self.assertEqual(
            {h: a[0] for h, a in mix},
            {"local": "work", "workstation": "backup", "dev-linux": "personal"},
        )

        for bad in (
            (["work"], "personal", ["local"]),
            (["mbp=work", "local=personal"], None, ["local"]),
            (["work", "dev-linux=personal"], None, ["local", "dev-linux"]),
            (["-oProxyCommand=x=work"], None, ["local"]),
        ):
            with self.assertRaises(ValueError):
                self.mod._parse_set_assignments(*bad)

    def test_status_note_vs_warning(self) -> None:
        t1 = {"id_token_email": "work@example.com", "token": {"refresh_token": "rt-1"}}
        t2 = {"id_token_email": "work@example.com", "token": {"refresh_token": "rt-2"}}
        t3 = {"id_token_email": "personal@example.com", "token": {"refresh_token": "rt-3"}}
        with mock.patch.object(self.mod, "is_macos", return_value=False), \
             mock.patch.object(self.mod, "find_linux_ssh_ls", return_value=[]):
            self.mod.write_secret_json(self.mod.ACTIVE_TOKEN_FILE, t1)
            self.mod.write_secret_json(self.mod.APP2_TOKEN_FILE, t2)
            b1 = io.StringIO()
            with contextlib.redirect_stdout(b1):
                rc1 = self.mod.cmd_status(type("A", (), {"json": False})())
            self.assertEqual(rc1, 0)
            self.assertIn("NOTE", b1.getvalue())
            self.assertNotIn("WARNING", b1.getvalue())

            self.mod.write_secret_json(self.mod.APP2_TOKEN_FILE, t3)
            b2 = io.StringIO()
            with contextlib.redirect_stdout(b2):
                rc2 = self.mod.cmd_status(type("A", (), {"json": False})())
            self.assertEqual(rc2, 2)
            self.assertIn("WARNING", b2.getvalue())

    def test_rm_requires_exact_match(self) -> None:
        self._seed_accounts()
        with self.assertRaises(KeyError):
            self.mod.resolve_exact_account("back")

        self.mod.write_secret_json(
            self.mod.ACTIVE_TOKEN_FILE,
            {"id_token_email": "backup@example.com", "token": {"refresh_token": "rt-backup"}},
        )
        with mock.patch.object(self.mod, "read_active_credential", return_value={"id_token_email": "backup@example.com", "token": {"refresh_token": "rt-backup"}}):
            rc = self.mod.cmd_rm(type("A", (), {"account": "backup", "hosts": None, "all_hosts": False})())
        self.assertEqual(rc, 0)
        self.assertFalse((self.mod.ACCOUNTS_DIR / "backup.json").exists())
        self.assertTrue(self.mod.ACTIVE_TOKEN_FILE.exists())

    def test_remote_sync_py_timestamp_and_force(self) -> None:
        with tempfile.TemporaryDirectory(prefix="agy-acct-remote-") as rtmp:
            renv = dict(os.environ, HOME=rtmp)
            payload_1 = {
                "force": False,
                "items": [{
                    "alias": "work",
                    "token": {"id_token_email": "work@example.com", "token": {"refresh_token": "rt-new"}},
                    "meta": {"email": "work@example.com", "updated_at": "2026-12-01T00:00:00Z"},
                }],
            }
            p1 = subprocess.run([sys.executable, "-c", self.mod.REMOTE_SYNC_PY], input=json.dumps(payload_1), text=True, capture_output=True, env=renv, check=True)
            self.assertEqual(json.loads(p1.stdout)["results"], {"work": "synced"})

            p2 = subprocess.run([sys.executable, "-c", self.mod.REMOTE_SYNC_PY], input=json.dumps(payload_1), text=True, capture_output=True, env=renv, check=True)
            self.assertEqual(json.loads(p2.stdout)["results"], {"work": "up-to-date"})

            payload_old = {
                "force": False,
                "items": [{
                    "alias": "work",
                    "token": {"id_token_email": "work@example.com", "token": {"refresh_token": "rt-old"}},
                    "meta": {"email": "work@example.com", "updated_at": "2026-11-01T00:00:00Z"},
                }],
            }
            p3 = subprocess.run([sys.executable, "-c", self.mod.REMOTE_SYNC_PY], input=json.dumps(payload_old), text=True, capture_output=True, env=renv, check=True)
            self.assertEqual(json.loads(p3.stdout)["results"], {"work": "kept-newer"})

            payload_old["force"] = True
            p4 = subprocess.run([sys.executable, "-c", self.mod.REMOTE_SYNC_PY], input=json.dumps(payload_old), text=True, capture_output=True, env=renv, check=True)
            self.assertEqual(json.loads(p4.stdout)["results"], {"work": "synced"})

    def test_linux_dual_token_and_aqua_ipc(self) -> None:
        with mock.patch.object(self.mod, "is_macos", return_value=False):
            self.mod.write_active_credential({"auth_method": "consumer", "id_token_email": "a@b.c", "token": {"refresh_token": "r1"}})
            self.assertEqual(stat.S_IMODE(self.mod.ACTIVE_TOKEN_FILE.stat().st_mode), 0o600)
            self.assertEqual(stat.S_IMODE(self.mod.APP2_TOKEN_FILE.stat().st_mode), 0o600)
            self.mod.delete_active_credential_only_local()
            self.assertFalse(self.mod.ACTIVE_TOKEN_FILE.exists())
            self.assertFalse(self.mod.APP2_TOKEN_FILE.exists())

        plist_xml = self.mod._launchd_kc_plist_content()
        self.assertIn("<string>io.github.agy-acct.keychain</string>", plist_xml)
        self.assertIn("<key>ThrottleInterval</key>", plist_xml)
        self.assertIn("<integer>0</integer>", plist_xml)
        self.assertIn("<string>_kc-apply</string>", plist_xml)

        store = {}
        def fake_w(payload):
            store["raw"] = "go-keyring-base64:mock"
            store["obj"] = payload
        def fake_r():
            return (store["raw"], 0, "") if "raw" in store else (None, 44, "not found")
        def fake_d():
            store.clear()

        with mock.patch.object(self.mod, "_write_keychain_direct", side_effect=fake_w), \
             mock.patch.object(self.mod, "_read_keychain_direct", side_effect=fake_r), \
             mock.patch.object(self.mod, "_delete_keychain_direct", side_effect=fake_d):
            self.mod.write_secret_json(self.mod.KC_REQ_FILE, {"nonce": "n1", "op": "write", "payload": {"id_token_email": "x@y.z"}})
            self.assertEqual(self.mod._cmd_internal_kc_apply(None), 0)
            self.assertTrue(json.loads(self.mod.KC_RESP_FILE.read_text())["ok"])

            self.mod.write_secret_json(self.mod.KC_REQ_FILE, {"nonce": "n2", "op": "read"})
            self.assertEqual(self.mod._cmd_internal_kc_apply(None), 0)
            r2 = json.loads(self.mod.KC_RESP_FILE.read_text())
            self.assertTrue(r2["ok"] and r2["found"])

            self.mod.write_secret_json(self.mod.KC_REQ_FILE, {"nonce": "n3", "op": "delete"})
            self.assertEqual(self.mod._cmd_internal_kc_apply(None), 0)
            self.assertEqual(store, {})

    def test_help_clean_and_deidentified(self) -> None:
        help_txt = self.mod.build_parser().format_help()
        for hidden in ("_kc-apply", "_setup-aqua", "==SUPPRESS=="):
            self.assertNotIn(hidden, help_txt)
        for cmd in ("list", "status", "all-status", "use", "set", "sync", "add", "save", "rm", "hosts", "init", "quota", "meta", "config-export", "config-import", "stats"):
            self.assertIn(cmd, help_txt)

        defaults = self.mod.default_config()
        self.assertEqual(defaults["hosts"], ["local"])
        self.assertEqual(defaults["launchd_label"], "io.github.agy-acct.keychain")

        for target_file in (CLI_PATH, REPO_ROOT / "config.example.json"):
            content = target_file.read_text(encoding="utf-8")
            self.assertNotIn("/Users/", content, f"Hardcoded /Users/ path in {target_file}")
            self.assertNotIn("@gmail.com", content.lower(), f"Hardcoded personal email in {target_file}")

    def test_keychain_missing_email_inference_and_save(self) -> None:
        self._seed_accounts()
        old_tok = {"auth_method": "consumer", "id_token_email": "work@example.com", "token": {"refresh_token": "rt-work"}}
        fresh_kc = {"auth_method": "consumer", "token": {"refresh_token": "rt-fresh-reauth"}, "writer_id": "app2"}
        self.mod.write_secret_json(self.mod.ACTIVE_TOKEN_FILE, old_tok)
        self.mod.APP2_STORAGE_FILE.parent.mkdir(parents=True, exist_ok=True)
        self.mod.APP2_STORAGE_FILE.write_text(
            json.dumps({"agy.onboarding.lastLoginUsername": "work@example.com"}),
            encoding="utf-8",
        )

        written_kc: list[dict] = []
        with mock.patch.object(self.mod, "is_macos", return_value=True), \
             mock.patch.object(self.mod, "read_keychain_with_status", return_value=(fresh_kc, None)), \
             mock.patch.object(self.mod, "read_keychain_credential", return_value=fresh_kc), \
             mock.patch.object(self.mod, "find_macos_antigravity_pids", return_value=[9999]), \
             mock.patch.object(self.mod, "write_keychain_credential", side_effect=lambda p: written_kc.append(p)):
            st = self.mod.collect_status_data()
            self.assertEqual(st["active_email"], "work@example.com")
            self.assertEqual(st["kc_email"], "work@example.com")
            self.assertEqual(st["rt_hash"], self.mod.token_hash(fresh_kc))
            self.assertEqual(st["saved_alias"], "work")
            self.assertTrue(st["can_update_saved"])
            self.assertEqual(st["warnings"], [])
            self.assertTrue(any("agy-acct save" in n for n in st["notes"]))

            buf = io.StringIO()
            with contextlib.redirect_stdout(buf):
                rc = self.mod.cmd_save(type("A", (), {"alias": None, "email": None, "json": True})())
            self.assertEqual(rc, 0)
            res = json.loads(buf.getvalue())
            self.assertEqual(res["alias"], "work")
            self.assertEqual(res["email"], "work@example.com")
            self.assertEqual(res["rt_hash"], self.mod.token_hash(fresh_kc))

        saved_obj = json.loads((self.mod.ACCOUNTS_DIR / "work.json").read_text(encoding="utf-8"))
        self.assertEqual(saved_obj["id_token_email"], "work@example.com")
        self.assertEqual(saved_obj["token"]["refresh_token"], "rt-fresh-reauth")
        self.assertEqual(len(written_kc), 1)
        self.assertEqual(written_kc[0]["id_token_email"], "work@example.com")
        self.assertEqual(
            json.loads(self.mod.APP2_TOKEN_FILE.read_text(encoding="utf-8"))["token"]["refresh_token"],
            "rt-fresh-reauth",
        )

    def _install_fake_agy(self, log_path: Path) -> Path:
        bin_dir = self.tmp_path / ".local" / "bin"
        bin_dir.mkdir(parents=True, exist_ok=True)
        fake_agy = bin_dir / "agy"
        script = f"""#!{sys.executable}
import datetime as dt, json, os, sys
from pathlib import Path

home = Path(os.environ.get("HOME", ""))
tok_path = home / ".gemini" / "antigravity-cli" / "antigravity-oauth-token"
email = ""
if tok_path.exists():
    try:
        email = str(json.loads(tok_path.read_text(encoding="utf-8")).get("id_token_email", ""))
    except Exception:
        email = ""

with open({str(log_path)!r}, "a", encoding="utf-8") as fh:
    fh.write(json.dumps({{
        "home": str(home),
        "force": os.environ.get("AGY_CLI_FORCE_FILE_TOKEN_STORAGE"),
        "email": email,
        "argv": sys.argv[1:],
    }}) + "\\n")

if email == "expired@example.com":
    print("Error: Please sign in to view account usage. Launch the CLI without arguments to sign in.")
    sys.exit(0)

if email == "rotate@example.com" and tok_path.exists():
    obj = json.loads(tok_path.read_text(encoding="utf-8"))
    obj["token"]["refresh_token"] = "rt-rotated"
    tok_path.write_text(json.dumps(obj), encoding="utf-8")

if email == "ready@example.com":
    now_utc = dt.datetime.now(dt.timezone.utc)
    weekly_full = (now_utc + dt.timedelta(days=7, seconds=2)).strftime("%Y-%m-%dT%H:%M:%SZ")
    five_hour_full = (now_utc + dt.timedelta(hours=5, seconds=2)).strftime("%Y-%m-%dT%H:%M:%SZ")
    payload = {{
        "status": "SUCCESS",
        "command": {{
            "name": "usage",
            "data": {{
                "groups": [
                    {{
                        "name": "Gemini Models",
                        "buckets": [
                            {{
                                "id": "gemini-weekly",
                                "name": "Weekly Limit Remaining",
                                "window": "weekly",
                                "remaining_fraction": 1.0,
                                "reset_time": weekly_full,
                                "description": "",
                            }},
                            {{
                                "id": "gemini-5h",
                                "name": "Five Hour Limit Remaining",
                                "window": "5h",
                                "remaining_fraction": 1.0,
                                "reset_time": five_hour_full,
                                "description": "",
                            }},
                        ],
                    }},
                    {{
                        "name": "Claude and GPT models",
                        "buckets": [
                            {{
                                "id": "3p-weekly",
                                "name": "Weekly Limit Remaining",
                                "window": "weekly",
                                "remaining_fraction": 0.42,
                                "reset_time": "2026-12-22T07:41:07Z",
                                "description": "You have used some of your weekly limit.",
                            }},
                            {{
                                "id": "3p-5h",
                                "name": "Five Hour Limit Remaining",
                                "window": "5h",
                                "disabled": True,
                                "remaining_fraction": 1,
                            }},
                        ],
                    }},
                ]
            }},
        }},
    }}
    print(json.dumps(payload))
    sys.exit(0)

if email == "decoupled@example.com":
    now_utc = dt.datetime.now(dt.timezone.utc)
    weekly_decoupled = (now_utc + dt.timedelta(hours=21)).strftime("%Y-%m-%dT%H:%M:%SZ")
    five_hour_decoupled = (now_utc + dt.timedelta(hours=2)).strftime("%Y-%m-%dT%H:%M:%SZ")
    payload = {{
        "status": "SUCCESS",
        "command": {{
            "name": "usage",
            "data": {{
                "groups": [
                    {{
                        "name": "Gemini Models",
                        "buckets": [
                            {{
                                "id": "gemini-weekly",
                                "name": "Weekly Limit Remaining",
                                "window": "weekly",
                                "remaining_fraction": 1.0,
                                "reset_time": weekly_decoupled,
                                "description": "",
                            }},
                            {{
                                "id": "gemini-5h",
                                "name": "Five Hour Limit Remaining",
                                "window": "5h",
                                "remaining_fraction": 1.0,
                                "reset_time": five_hour_decoupled,
                                "description": "",
                            }},
                        ],
                    }},
                    {{
                        "name": "Claude and GPT models",
                        "buckets": [
                            {{
                                "id": "3p-weekly",
                                "name": "Weekly Limit Remaining",
                                "window": "weekly",
                                "remaining_fraction": 0.42,
                                "reset_time": "2026-12-22T07:41:07Z",
                                "description": "You have used some of your weekly limit.",
                            }},
                            {{
                                "id": "3p-5h",
                                "name": "Five Hour Limit Remaining",
                                "window": "5h",
                                "disabled": True,
                                "remaining_fraction": 1,
                            }},
                        ],
                    }},
                ]
            }},
        }},
    }}
    print(json.dumps(payload))
    sys.exit(0)

payload = {{
    "status": "SUCCESS",
    "command": {{
        "name": "usage",
        "data": {{
            "groups": [
                {{
                    "name": "Gemini Models",
                    "buckets": [
                        {{
                            "id": "gemini-weekly",
                            "name": "Weekly Limit Remaining",
                            "window": "weekly",
                            "remaining_fraction": 0.42,
                            "reset_time": "2026-12-13T06:05:11Z",
                            "description": "You have used some of your weekly limit.",
                        }},
                        {{
                            "id": "gemini-5h",
                            "name": "Five Hour Limit Remaining",
                            "window": "5h",
                            "remaining_fraction": 0.85,
                            "reset_time": "2026-12-09T07:35:04Z",
                            "description": "You have used some of your 5-hour limit.",
                        }},
                    ],
                }},
                {{
                    "name": "Claude and GPT models",
                    "buckets": [
                        {{
                            "id": "3p-weekly",
                            "name": "Weekly Limit Remaining",
                            "window": "weekly",
                            "remaining_fraction": 0,
                            "reset_time": "2026-12-14T14:59:46Z",
                        }},
                        {{
                            "id": "3p-5h",
                            "name": "Five Hour Limit Remaining",
                            "window": "5h",
                            "disabled": True,
                            "remaining_fraction": 1,
                        }},
                    ],
                }},
            ]
        }},
    }},
}}
print(json.dumps(payload))
"""
        fake_agy.write_text(script, encoding="utf-8")
        os.chmod(fake_agy, 0o755)
        return fake_agy

    def _seed_quota_account(self, alias: str, email: str, rt: str = "rt-init") -> None:
        self.mod.ensure_accounts_dir()
        self.mod.write_secret_json(
            self.mod.ACCOUNTS_DIR / f"{alias}.json",
            {"auth_method": "consumer", "id_token_email": email, "token": {"refresh_token": rt}},
        )

    def test_quota_isolated_success_and_cleanup(self) -> None:
        log_path = self.tmp_path / "agy_calls.jsonl"
        self._install_fake_agy(log_path)
        self._seed_quota_account("acctok", "ok@example.com", "rt-ok")

        buf = io.StringIO()
        with mock.patch.object(self.mod, "read_active_credential", return_value=None), \
             mock.patch.object(sys, "argv", ["agy-acct", "quota", "acctok", "--json"]), \
             contextlib.redirect_stdout(buf):
            rc = self.mod.main()

        self.assertEqual(rc, 0)
        report = json.loads(buf.getvalue())
        self.assertEqual(report["version"], self.mod.__version__)
        acct = report["accounts"][0]
        self.assertTrue(acct["ok"])
        self.assertEqual(acct["source"], "saved")
        self.assertFalse(acct["from_cache"])
        claude_buckets = acct["groups"][1]["buckets"]
        self.assertEqual(claude_buckets[0]["remaining_fraction"], 0.0)
        self.assertTrue(claude_buckets[1]["disabled"])

        calls = [json.loads(line) for line in log_path.read_text(encoding="utf-8").splitlines()]
        self.assertEqual(len(calls), 1)
        self.assertEqual(calls[0]["force"], "1")
        self.assertNotEqual(calls[0]["home"], str(self.tmp_path))
        self.assertFalse(Path(calls[0]["home"]).exists())

    def test_quota_needs_login_and_exit_code(self) -> None:
        log_path = self.tmp_path / "agy_calls.jsonl"
        self._install_fake_agy(log_path)
        self._seed_quota_account("acctexp", "expired@example.com", "rt-exp")

        buf = io.StringIO()
        with mock.patch.object(self.mod, "read_active_credential", return_value=None), \
             mock.patch.object(sys, "argv", ["agy-acct", "quota", "acctexp", "--json"]), \
             contextlib.redirect_stdout(buf):
            rc = self.mod.main()

        self.assertEqual(rc, 1)
        report = json.loads(buf.getvalue())
        acct = report["accounts"][0]
        self.assertFalse(acct["ok"])
        self.assertTrue(acct["needs_login"])
        self.assertIn("sign in", acct["error"].lower())

    def test_quota_cache_reuse_and_refresh(self) -> None:
        log_path = self.tmp_path / "agy_calls.jsonl"
        self._install_fake_agy(log_path)
        self._seed_quota_account("acctok", "ok@example.com", "rt-ok")

        with mock.patch.object(self.mod, "read_active_credential", return_value=None):
            buf1 = io.StringIO()
            with mock.patch.object(sys, "argv", ["agy-acct", "quota", "--json"]), contextlib.redirect_stdout(buf1):
                self.assertEqual(self.mod.main(), 0)
            self.assertFalse(json.loads(buf1.getvalue())["accounts"][0]["from_cache"])

            buf2 = io.StringIO()
            with mock.patch.object(sys, "argv", ["agy-acct", "quota", "--json"]), contextlib.redirect_stdout(buf2):
                self.assertEqual(self.mod.main(), 0)
            self.assertTrue(json.loads(buf2.getvalue())["accounts"][0]["from_cache"])
            self.assertEqual(len(log_path.read_text(encoding="utf-8").splitlines()), 1)

            buf3 = io.StringIO()
            with mock.patch.object(sys, "argv", ["agy-acct", "quota", "--refresh", "--json"]), contextlib.redirect_stdout(buf3):
                self.assertEqual(self.mod.main(), 0)
            self.assertFalse(json.loads(buf3.getvalue())["accounts"][0]["from_cache"])
            self.assertEqual(len(log_path.read_text(encoding="utf-8").splitlines()), 2)

    def test_quota_token_rotation_writes_back(self) -> None:
        log_path = self.tmp_path / "agy_calls.jsonl"
        self._install_fake_agy(log_path)
        self._seed_quota_account("acctrot", "rotate@example.com", "rt-old")

        buf = io.StringIO()
        with mock.patch.object(self.mod, "read_active_credential", return_value=None), \
             mock.patch.object(sys, "argv", ["agy-acct", "quota", "--json"]), \
             contextlib.redirect_stdout(buf):
            rc = self.mod.main()

        self.assertEqual(rc, 0)
        acct = json.loads(buf.getvalue())["accounts"][0]
        self.assertTrue(acct["token_rotated"])

        acct_path = self.mod.ACCOUNTS_DIR / "acctrot.json"
        saved = json.loads(acct_path.read_text(encoding="utf-8"))
        self.assertEqual(saved["token"]["refresh_token"], "rt-rotated")
        self.assertEqual(stat.S_IMODE(acct_path.stat().st_mode), 0o600)

    def test_quota_active_account_uses_live_path(self) -> None:
        log_path = self.tmp_path / "agy_calls.jsonl"
        self._install_fake_agy(log_path)
        self._seed_quota_account("acctok", "ok@example.com", "rt-ok")

        live_cred = {"id_token_email": "ok@example.com", "token": {"refresh_token": "rt-ok"}}
        buf = io.StringIO()
        with mock.patch.object(self.mod, "read_active_credential", return_value=live_cred), \
             mock.patch.object(sys, "argv", ["agy-acct", "quota", "--json"]), \
             contextlib.redirect_stdout(buf):
            rc = self.mod.main()

        self.assertEqual(rc, 0)
        acct = json.loads(buf.getvalue())["accounts"][0]
        self.assertEqual(acct["source"], "live")
        calls = [json.loads(line) for line in log_path.read_text(encoding="utf-8").splitlines()]
        self.assertEqual(len(calls), 1)
        self.assertEqual(calls[0]["home"], str(self.tmp_path))
        self.assertIsNone(calls[0]["force"])

    def test_version_flag_matches_info_plist(self) -> None:
        res = subprocess.run(
            [sys.executable, str(CLI_PATH), "--version"],
            capture_output=True,
            text=True,
            check=True,
        )
        self.assertEqual(res.stdout.strip(), f"agy-acct {self.mod.__version__}")
        plist_path = REPO_ROOT / "macos" / "Resources" / "Info.plist"
        with plist_path.open("rb") as fh:
            plist_data = plistlib.load(fh)
        self.assertEqual(plist_data["CFBundleShortVersionString"], self.mod.__version__)

    def test_quota_ready_detection_and_filter(self) -> None:
        log_path = self.tmp_path / "agy_calls.jsonl"
        self._install_fake_agy(log_path)
        self._seed_quota_account("acctok", "ok@example.com", "rt-ok")
        self._seed_quota_account("acctready", "ready@example.com", "rt-ready")

        buf_json = io.StringIO()
        with mock.patch.object(self.mod, "read_active_credential", return_value=None), \
             mock.patch.object(sys, "argv", ["agy-acct", "quota", "--json"]), \
             contextlib.redirect_stdout(buf_json):
            rc = self.mod.main()
        self.assertEqual(rc, 0)
        accounts = {a["alias"]: a for a in json.loads(buf_json.getvalue())["accounts"]}
        ready_gem = accounts["acctready"]["groups"][0]["buckets"]
        ready_claude = accounts["acctready"]["groups"][1]["buckets"]
        self.assertTrue(ready_gem[0]["ready"])
        self.assertTrue(ready_gem[1]["ready"])
        self.assertFalse(ready_claude[0]["ready"])
        self.assertFalse(ready_claude[1]["ready"])

        buf_txt = io.StringIO()
        with mock.patch.object(self.mod, "read_active_credential", return_value=None), \
             mock.patch.object(sys, "argv", ["agy-acct", "quota", "acctready"]), \
             contextlib.redirect_stdout(buf_txt):
            self.assertEqual(self.mod.main(), 0)
        txt = buf_txt.getvalue()
        self.assertIn("W 100% (Ready)", txt)
        self.assertIn("5h 100% (Ready)", txt)
        gemini_part = txt.split(";")[0]
        self.assertNotIn("↻", gemini_part)

        buf_filt = io.StringIO()
        with mock.patch.object(self.mod, "read_active_credential", return_value=None), \
             mock.patch.object(sys, "argv", ["agy-acct", "quota", "--ready-only", "--json"]), \
             contextlib.redirect_stdout(buf_filt):
            self.assertEqual(self.mod.main(), 0)
        filtered = json.loads(buf_filt.getvalue())["accounts"]
        self.assertEqual([a["alias"] for a in filtered], ["acctready"])

    def _make_quota_entry(
        self,
        alias: str,
        *,
        ok: bool = True,
        stale: bool = False,
        needs_login: bool = False,
        error: str | None = None,
        gem_weekly_rf: float | None = 0.5,
        gem_weekly_reset: str | None = "2026-12-28T00:00:00Z",
        gem_weekly_desc: str = "You have used some of your weekly limit.",
        include_gem_weekly: bool = True,
        gem_5h_rf: float | None = 1.0,
        gem_5h_reset: str | None = "2026-12-26T05:00:00Z",
        gem_5h_desc: str = "",
        claude_rf: float | None = 1.0,
        fetched_at: str = "2026-12-26T00:00:00+00:00",
    ) -> dict:
        gem_buckets = []
        if include_gem_weekly:
            b = {
                "id": "gemini-weekly",
                "name": "Weekly Limit Remaining",
                "window": "weekly",
                "remaining_fraction": gem_weekly_rf,
                "reset_time": gem_weekly_reset,
                "disabled": False,
                "description": gem_weekly_desc,
            }
            b["ready"] = self.mod._is_bucket_ready(b, fetched_at=fetched_at)
            gem_buckets.append(b)
        b5 = {
            "id": "gemini-5h",
            "name": "Five Hour Limit Remaining",
            "window": "5h",
            "remaining_fraction": gem_5h_rf,
            "reset_time": gem_5h_reset,
            "disabled": False,
            "description": gem_5h_desc,
        }
        b5["ready"] = self.mod._is_bucket_ready(b5, fetched_at=fetched_at)
        gem_buckets.append(b5)

        groups = []
        if ok or stale:
            groups = [
                {"name": "Gemini Models", "buckets": gem_buckets},
                {
                    "name": "Claude and GPT models",
                    "buckets": [
                        {
                            "id": "3p-weekly",
                            "name": "Weekly Limit Remaining",
                            "window": "weekly",
                            "remaining_fraction": claude_rf,
                            "reset_time": None,
                            "disabled": False,
                            "description": "",
                            "ready": claude_rf is not None and claude_rf >= 0.9999,
                        }
                    ],
                },
            ]
        return {
            "alias": alias,
            "email": f"{alias}@example.com",
            "ok": ok,
            "source": "saved",
            "fetched_at": fetched_at,
            "from_cache": True,
            "stale": stale,
            "error": error,
            "needs_login": needs_login,
            "token_rotated": False,
            "rt_hash": f"hash-{alias}",
            "groups": groups,
        }

    def test_quota_sort_cd_four_tiers_and_edge_cases(self) -> None:
        items = [
            # Intentionally scrambled across all 4 tiers
            self._make_quota_entry("t4_no_weekly", include_gem_weekly=False),
            self._make_quota_entry("t3_zero_same_b", gem_weekly_rf=0.0, gem_weekly_reset="2026-12-29T00:00:00Z"),
            self._make_quota_entry("t2_ready_z", gem_weekly_rf=1.0, gem_weekly_reset=None, gem_weekly_desc=""),
            self._make_quota_entry("t1_same_low_b", gem_weekly_rf=0.40, gem_weekly_reset="2026-12-28T00:00:00Z"),
            self._make_quota_entry("t4_err", ok=False, error="timed out"),
            self._make_quota_entry("t3_tiny_soon", gem_weekly_rf=0.003, gem_weekly_reset="2026-12-27T00:00:00Z"),
            self._make_quota_entry("t1_full_active", gem_weekly_rf=1.0, gem_weekly_reset="2026-12-28T12:00:00.123456789Z", gem_weekly_desc="You have used some of your weekly limit."),
            self._make_quota_entry("t4_login", ok=False, needs_login=True, error="Please sign in"),
            self._make_quota_entry("t1_same_high", gem_weekly_rf=0.80, gem_weekly_reset="2026-12-28T00:00:00Z"),
            self._make_quota_entry("t2_ready_a", gem_weekly_rf=1.0, gem_weekly_reset="2027-01-02T00:00:02Z", gem_weekly_desc=""),
            self._make_quota_entry("t1_early_low", gem_weekly_rf=0.20, gem_weekly_reset="2026-12-27T01:00:00Z"),
            self._make_quota_entry("t3_zero_same_a", gem_weekly_rf=0.0, gem_weekly_reset="2026-12-29T00:00:00Z"),
            self._make_quota_entry("t1_half_pct", gem_weekly_rf=0.005, gem_weekly_reset="2026-12-28T06:00:00.5Z"),
            self._make_quota_entry("t4_no_reset", gem_weekly_rf=0.50, gem_weekly_reset=None, gem_weekly_desc="used"),
            self._make_quota_entry("t1_same_low_a", gem_weekly_rf=0.40, gem_weekly_reset="2026-12-28T00:00:00Z"),
            self._make_quota_entry("t1_stale", ok=False, stale=True, gem_weekly_rf=0.60, gem_weekly_reset="2026-12-29T00:00:00Z"),
            self._make_quota_entry("t3_zero_mid", gem_weekly_rf=0.0, gem_weekly_reset="2026-12-28T00:00:00Z"),
        ]

        ordered = [a["alias"] for a in self.mod._sort_quota_accounts(items, sort_mode="cd")]
        self.assertEqual(
            ordered,
            [
                # Tier 1: >= 1% displayed & active CD (earliest reset, then higher rf, then alias)
                "t1_early_low",
                "t1_same_high",
                "t1_same_low_a",
                "t1_same_low_b",
                "t1_half_pct",
                "t1_full_active",
                "t1_stale",
                # Tier 2: Ready (100% untouched), alias order (ignores early fake sliding reset)
                "t2_ready_a",
                "t2_ready_z",
                # Tier 3: Depleted (0% displayed, including 0.003) & active CD (earliest reset, then alias)
                "t3_tiny_soon",
                "t3_zero_mid",
                "t3_zero_same_a",
                "t3_zero_same_b",
                # Tier 4: Missing/error/needs_login/non-ready without reset, alias order
                "t4_err",
                "t4_login",
                "t4_no_reset",
                "t4_no_weekly",
            ],
        )

    def test_quota_cli_sort_flags_and_modes(self) -> None:
        now_dt = dt.datetime.now(dt.timezone.utc)
        now_iso = now_dt.isoformat()
        full_weekly_reset = (now_dt + dt.timedelta(days=7, seconds=2)).strftime("%Y-%m-%dT%H:%M:%SZ")
        full_5h_reset = (now_dt + dt.timedelta(hours=5, seconds=2)).strftime("%Y-%m-%dT%H:%M:%SZ")
        specs = [
            ("z_ready", 1.0, full_weekly_reset, "", 1.0, full_5h_reset, "", 0.20),
            ("a_tiny", 0.003, "2026-12-27T01:00:00Z", "used", 0.003, "2026-12-27T05:00:00Z", "used", 0.90),
            ("m_soon", 0.30, "2026-12-27T05:00:00Z", "used", 0.80, "2026-12-27T05:00:00Z", "used", 0.50),
            ("b_later", 0.85, "2026-12-30T05:00:00Z", "used", 0.85, "2026-12-27T05:00:00Z", "used", 0.10),
        ]
        cache_accounts = {}
        for alias, w_rf, w_reset, w_desc, h_rf, h_reset, h_desc, c_rf in specs:
            rt = f"rt-{alias}"
            self._seed_quota_account(alias, f"{alias}@example.com", rt)
            obj = {"auth_method": "consumer", "id_token_email": f"{alias}@example.com", "token": {"refresh_token": rt}}
            entry = self._make_quota_entry(
                alias,
                gem_weekly_rf=w_rf,
                gem_weekly_reset=w_reset,
                gem_weekly_desc=w_desc,
                gem_5h_rf=h_rf,
                gem_5h_reset=h_reset,
                gem_5h_desc=h_desc,
                claude_rf=c_rf,
                fetched_at=now_iso,
            )
            entry["rt_hash"] = self.mod.token_hash(obj)
            cache_accounts[alias] = entry
        self.mod._save_quota_cache({"accounts": cache_accounts})

        def run_sort(extra_args: list[str]) -> list[str]:
            buf = io.StringIO()
            with mock.patch.object(self.mod, "read_active_credential", return_value=None), \
                 mock.patch.object(sys, "argv", ["agy-acct", "quota", "--json", *extra_args]), \
                 contextlib.redirect_stdout(buf):
                rc = self.mod.main()
            self.assertEqual(rc, 0)
            return [a["alias"] for a in json.loads(buf.getvalue())["accounts"]]

        self.assertEqual(run_sort([]), ["a_tiny", "b_later", "m_soon", "z_ready"])
        self.assertEqual(run_sort(["--sort", "name"]), ["a_tiny", "b_later", "m_soon", "z_ready"])
        self.assertEqual(run_sort(["--sort", "cd"]), ["m_soon", "b_later", "z_ready", "a_tiny"])
        self.assertEqual(run_sort(["--sort", "ready"]), ["z_ready", "b_later", "m_soon", "a_tiny"])
        self.assertEqual(run_sort(["--sort", "gemini"]), ["z_ready", "b_later", "m_soon", "a_tiny"])
        self.assertEqual(run_sort(["--sort", "claude"]), ["a_tiny", "m_soon", "z_ready", "b_later"])
        self.assertEqual(run_sort(["--ready-only", "--sort", "cd"]), ["z_ready"])

        # Verify text output renders 0.003 as 0% and follows --sort cd order
        buf_txt = io.StringIO()
        with mock.patch.object(self.mod, "read_active_credential", return_value=None), \
             mock.patch.object(sys, "argv", ["agy-acct", "quota", "--sort", "cd"]), \
             contextlib.redirect_stdout(buf_txt):
            self.assertEqual(self.mod.main(), 0)
        lines = [ln for ln in buf_txt.getvalue().splitlines() if ln.strip()]
        self.assertEqual([ln.split()[0] for ln in lines], ["m_soon", "b_later", "z_ready", "a_tiny"])
        self.assertIn("W 0%", lines[-1])

        # Verify invalid --sort is rejected by argparse
        with mock.patch.object(sys, "argv", ["agy-acct", "quota", "--sort", "bogus"]), \
             contextlib.redirect_stderr(io.StringIO()):
            with self.assertRaises(SystemExit) as ctx:
                self.mod.main()
            self.assertEqual(ctx.exception.code, 2)

    def test_quota_parity_edge_cases(self) -> None:
        # Whitespace reset_time treated identically to None/empty (Ready -> Tier 2)
        ws_bucket = {"remaining_fraction": 1.0, "description": "used", "reset_time": "   "}
        self.assertTrue(self.mod._is_bucket_ready(ws_bucket))
        ws_item = self._make_quota_entry("ws_ready", gem_weekly_rf=1.0, gem_weekly_reset="   ", gem_weekly_desc="used")
        self.assertEqual(self.mod._gemini_cd_sort_key(ws_item)[0], 2)

        # Non-finite fractions must never be marked Ready and must not crash text formatting
        for bad_rf in (float("nan"), float("inf"), float("-inf")):
            self.assertFalse(self.mod._is_bucket_ready({"remaining_fraction": bad_rf, "description": "", "reset_time": None}))
            summary = self.mod._format_quota_group_summary(
                {"name": "Gemini Models", "buckets": [{"window": "weekly", "remaining_fraction": bad_rf, "description": "used", "reset_time": "2026-12-28T00:00:00Z"}]},
                dt.datetime(2026, 12, 26, 0, 0, tzinfo=dt.timezone.utc),
            )
            self.assertIn("W -", summary)
        bad_str_summary = self.mod._format_quota_group_summary(
            {"name": "Gemini Models", "buckets": [{"window": "weekly", "remaining_fraction": "corrupt", "description": "used", "reset_time": None}]},
            dt.datetime(2026, 12, 26, 0, 0, tzinfo=dt.timezone.utc),
        )
        self.assertIn("W -", bad_str_summary)

        # Exact half-away-from-zero rounding avoids IEEE 754 nextafter(0.5, 0) + 0.5 == 1.0 drift
        just_below_half = 0.004999999999999999
        self.assertEqual(self.mod._displayed_percent(just_below_half), 0)
        self.assertEqual(self.mod._displayed_percent(0.005), 1)
        below_item = self._make_quota_entry("below_half", gem_weekly_rf=just_below_half, gem_weekly_reset="2026-12-27T00:00:00Z")
        self.assertEqual(self.mod._gemini_cd_sort_key(below_item)[0], 3)

        # Compact timezone offsets (+0800) parse identically on Python 3.9 and 3.11+
        parsed_compact = self.mod._parse_iso_dt("2026-12-28T12:00:00+0800")
        self.assertIsNotNone(parsed_compact)
        self.assertEqual(parsed_compact, dt.datetime(2026, 12, 28, 4, 0, tzinfo=dt.timezone.utc))
        parsed_compact_frac = self.mod._parse_iso_dt("2026-12-28T12:00:00.123+0800")
        self.assertIsNotNone(parsed_compact_frac)
        self.assertEqual(parsed_compact_frac, dt.datetime(2026, 12, 28, 4, 0, 0, 123000, tzinfo=dt.timezone.utc))

    # --- v0.3.0 tests ---

    def test_switch_lock_contention_exit_5_and_symlink_refusal(self) -> None:
        self._seed_accounts()
        lock_path = self.mod.SWITCH_LOCK_FILE
        lock_path.parent.mkdir(parents=True, exist_ok=True)
        ext_fd = os.open(lock_path, os.O_CREAT | os.O_RDWR, 0o600)
        try:
            fcntl.flock(ext_fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
            for argv in (
                ["agy-acct", "use", "work"],
                ["agy-acct", "save", "work"],
                ["agy-acct", "meta", "work", "--note", "blocked"],
            ):
                err_buf = io.StringIO()
                with mock.patch.object(sys, "argv", argv), contextlib.redirect_stderr(err_buf):
                    rc = self.mod.main()
                self.assertEqual(rc, 5, f"Expected exit 5 for {argv}, got {rc}: {err_buf.getvalue()}")
        finally:
            fcntl.flock(ext_fd, fcntl.LOCK_UN)
            os.close(ext_fd)

        # Lock file must NEVER be unlinked and must keep 0600 mode
        self.assertTrue(lock_path.exists())
        self.assertEqual(stat.S_IMODE(lock_path.stat().st_mode), 0o600)

        # Symlink target refusal on credential write
        real_target = self.tmp_path / "decoy.txt"
        real_target.write_text("original", encoding="utf-8")
        sym_path = self.tmp_path / "sym-token.json"
        sym_path.symlink_to(real_target)
        with self.assertRaises(RuntimeError):
            self.mod.write_secret_text(sym_path, "overwrite")
        self.assertEqual(real_target.read_text(encoding="utf-8"), "original")

        # Symlink refusal on .switch.lock
        lock_path.unlink()
        lock_path.symlink_to(real_target)
        with self.assertRaises(RuntimeError):
            with self.mod.acquire_switch_lock():
                pass

    def test_macos_safe_switch_order_and_recovery_on_write_failure(self) -> None:
        self._seed_accounts()
        events: list[str] = []
        app2_running = {"val": True}
        ide_running = {"val": True}
        hub_alive = {"val": True}
        hub_spec = {
            "pid": 42424,
            "ppid": 1,
            "standalone": True,
            "argv": [str(self.tmp_path / ".local" / "bin" / "agy"), "--hub", "--app_data_dir=antigravity"],
            "cwd": str(self.tmp_path),
        }

        def fake_subproc_run(cmd, *args, **kwargs):
            if cmd[:2] == ["osascript", "-e"]:
                script = cmd[2]
                if '"Antigravity"' in script:
                    events.append("quit-app2")
                    app2_running["val"] = False
                elif '"Antigravity IDE"' in script:
                    events.append("quit-ide")
                    ide_running["val"] = False
                return subprocess.CompletedProcess(cmd, 0, "", "")
            if cmd[:2] == ["open", "-a"]:
                target = cmd[2]
                if "Antigravity IDE.app" in target:
                    events.append("open-ide")
                else:
                    events.append("open-app2")
                return subprocess.CompletedProcess(cmd, 0, "", "")
            return subprocess.CompletedProcess(cmd, 0, "", "")

        def fake_stop_hubs(hubs, timeout=5.0):
            events.append("stop-hub")
            hub_alive["val"] = False
            return hubs, []

        def fake_restart_hubs(hubs):
            events.append("restart-hub")
            hub_alive["val"] = True
            return [55555]

        def fake_write_cred(obj):
            events.append("write-cred")

        idle_hub = {
            "hub_pids": [],
            "live_hub_email": "work@example.com",
            "live_hub_tier": "pro",
            "live_hub_tier_name": "Google AI Pro",
            "active_trajectories": 0,
            "client_busy": False,
            "rpc_unreachable": False,
            "live_hub_count": 0,
        }

        buf = io.StringIO()
        with mock.patch.object(self.mod, "is_macos", return_value=True), \
             mock.patch.object(self.mod, "_process_uses_antigravity_app", return_value=False), \
             mock.patch.object(self.mod, "probe_live_hub", return_value=idle_hub), \
             mock.patch.object(self.mod, "find_macos_antigravity_pids", side_effect=lambda: [101] if app2_running["val"] else []), \
             mock.patch.object(self.mod, "read_macos_ide_info", return_value={"installed": True, "ide_version": "2.10.0", "shares_login": True, "executable": "/Applications/Antigravity IDE.app/Contents/MacOS/Electron", "language_servers": []}), \
             mock.patch.object(self.mod, "find_macos_ide_pids", side_effect=lambda: [202] if ide_running["val"] else []), \
             mock.patch.object(self.mod, "find_standalone_agy_hubs", return_value=[hub_spec]), \
             mock.patch.object(self.mod, "_stop_standalone_agy_hubs", side_effect=fake_stop_hubs), \
             mock.patch.object(self.mod, "_restart_standalone_agy_hubs", side_effect=fake_restart_hubs), \
             mock.patch.object(self.mod, "write_active_credential", side_effect=fake_write_cred), \
             mock.patch.object(self.mod.subprocess, "run", side_effect=fake_subproc_run), \
             mock.patch.object(sys, "argv", ["agy-acct", "use", "work", "--restart-app", "--json"]), \
             contextlib.redirect_stdout(buf):
            rc = self.mod.main()

        self.assertEqual(rc, 0)
        self.assertEqual(
            events,
            ["quit-app2", "quit-ide", "stop-hub", "write-cred", "restart-hub", "open-app2", "open-ide"],
        )
        res = json.loads(buf.getvalue())
        self.assertEqual(
            set(res.keys()),
            {"host", "ok", "alias", "email", "credential_written", "reopen_status", "identity_confirmed", "detail"},
        )
        self.assertTrue(res["ok"])
        self.assertTrue(res["credential_written"])
        self.assertEqual(res["reopen_status"], "restarted")
        self.assertTrue(res["identity_confirmed"])

        # Recovery path: even if credential write fails, stopped hub + apps MUST be restarted
        events.clear()
        app2_running["val"] = True
        ide_running["val"] = True
        with mock.patch.object(self.mod, "is_macos", return_value=True), \
             mock.patch.object(self.mod, "_process_uses_antigravity_app", return_value=False), \
             mock.patch.object(self.mod, "probe_live_hub", return_value=idle_hub), \
             mock.patch.object(self.mod, "find_macos_antigravity_pids", side_effect=lambda: [101] if app2_running["val"] else []), \
             mock.patch.object(self.mod, "read_macos_ide_info", return_value={"installed": True, "ide_version": "2.10.0", "shares_login": True, "executable": "/Applications/Antigravity IDE.app/Contents/MacOS/Electron", "language_servers": []}), \
             mock.patch.object(self.mod, "find_macos_ide_pids", side_effect=lambda: [202] if ide_running["val"] else []), \
             mock.patch.object(self.mod, "find_standalone_agy_hubs", return_value=[hub_spec]), \
             mock.patch.object(self.mod, "_stop_standalone_agy_hubs", side_effect=fake_stop_hubs), \
             mock.patch.object(self.mod, "_restart_standalone_agy_hubs", side_effect=fake_restart_hubs), \
             mock.patch.object(self.mod, "write_active_credential", side_effect=RuntimeError("keychain locked")), \
             mock.patch.object(self.mod.subprocess, "run", side_effect=fake_subproc_run):
            with self.assertRaises(RuntimeError):
                self.mod.apply_local_switch("work", restart_app=True, quiet=True)
        self.assertEqual(
            events,
            ["quit-app2", "quit-ide", "stop-hub", "restart-hub", "open-app2", "open-ide"],
        )

    def test_macos_quit_failed_and_quit_timeout_honest_reporting(self) -> None:
        self._seed_accounts()
        open_calls: list[list[str]] = []
        idle_hub = {
            "hub_pids": [], "live_hub_email": None, "live_hub_tier": None,
            "live_hub_tier_name": None, "active_trajectories": 0,
            "client_busy": False, "rpc_unreachable": False, "live_hub_count": 0,
        }

        def fake_run_fail(cmd, *args, **kwargs):
            if cmd[:2] == ["open", "-a"]:
                open_calls.append(cmd)
            if cmd[:2] == ["osascript", "-e"]:
                return subprocess.CompletedProcess(cmd, 1, "", "Not authorized")
            return subprocess.CompletedProcess(cmd, 0, "", "")

        with mock.patch.object(self.mod, "is_macos", return_value=True), \
             mock.patch.object(self.mod, "_process_uses_antigravity_app", return_value=False), \
             mock.patch.object(self.mod, "probe_live_hub", return_value=idle_hub), \
             mock.patch.object(self.mod, "find_macos_antigravity_pids", return_value=[303]), \
             mock.patch.object(self.mod, "read_macos_ide_info", return_value={"installed": False, "ide_version": None, "shares_login": False, "executable": None, "language_servers": []}), \
             mock.patch.object(self.mod, "find_standalone_agy_hubs", return_value=[]), \
             mock.patch.object(self.mod, "write_active_credential"), \
             mock.patch.object(self.mod.subprocess, "run", side_effect=fake_run_fail):
            self.assertEqual(self.mod.restart_macos_antigravity_app(timeout=0.05), "quit-failed")
            self.assertEqual(open_calls, [])

            buf = io.StringIO()
            with mock.patch.object(sys, "argv", ["agy-acct", "use", "work", "--restart-app", "--json"]), \
                 contextlib.redirect_stdout(buf):
                rc = self.mod.main()
            self.assertEqual(rc, 1)
            res = json.loads(buf.getvalue())
            self.assertFalse(res["ok"])
            self.assertTrue(res["credential_written"])
            self.assertEqual(res["reopen_status"], "quit-failed")
            self.assertEqual(open_calls, [])

        # Timeout case: osascript exits 0, but PID never exits
        def fake_run_ok(cmd, *args, **kwargs):
            if cmd[:2] == ["open", "-a"]:
                open_calls.append(cmd)
            return subprocess.CompletedProcess(cmd, 0, "", "")

        with mock.patch.object(self.mod, "is_macos", return_value=True), \
             mock.patch.object(self.mod, "_process_uses_antigravity_app", return_value=False), \
             mock.patch.object(self.mod, "probe_live_hub", return_value=idle_hub), \
             mock.patch.object(self.mod, "find_macos_antigravity_pids", return_value=[404]), \
             mock.patch.object(self.mod, "read_macos_ide_info", return_value={"installed": False, "ide_version": None, "shares_login": False, "executable": None, "language_servers": []}), \
             mock.patch.object(self.mod, "find_standalone_agy_hubs", return_value=[]), \
             mock.patch.object(self.mod.subprocess, "run", side_effect=fake_run_ok), \
             mock.patch.object(self.mod.time, "sleep"):
            self.assertEqual(self.mod.restart_macos_antigravity_app(timeout=0.0), "quit-timeout")
            self.assertEqual(open_calls, [])

        # Partial quit-failed: App2 quits cleanly, IDE fails to quit -> MUST write credential BEFORE reopening App2, and NEVER launch IDE
        partial_events: list[str] = []
        app2_alive = {"val": True}

        def fake_partial_run(cmd, *args, **kwargs):
            if cmd[:2] == ["osascript", "-e"]:
                if '"Antigravity"' in cmd[2]:
                    partial_events.append("quit-app2")
                    app2_alive["val"] = False
                    return subprocess.CompletedProcess(cmd, 0, "", "")
                if '"Antigravity IDE"' in cmd[2]:
                    partial_events.append("quit-ide-fail")
                    return subprocess.CompletedProcess(cmd, 1, "", "User canceled")
            if cmd[:2] == ["open", "-a"]:
                partial_events.append("open-ide" if "Antigravity IDE.app" in cmd[2] else "open-app2")
                return subprocess.CompletedProcess(cmd, 0, "", "")
            return subprocess.CompletedProcess(cmd, 0, "", "")

        buf_partial = io.StringIO()
        with mock.patch.object(self.mod, "is_macos", return_value=True), \
             mock.patch.object(self.mod, "_process_uses_antigravity_app", return_value=False), \
             mock.patch.object(self.mod, "probe_live_hub", return_value=idle_hub), \
             mock.patch.object(self.mod, "find_macos_antigravity_pids", side_effect=lambda: [505] if app2_alive["val"] else []), \
             mock.patch.object(self.mod, "read_macos_ide_info", return_value={"installed": True, "ide_version": "2.10.0", "shares_login": True, "executable": "/Applications/Antigravity IDE.app/Contents/MacOS/Electron", "language_servers": []}), \
             mock.patch.object(self.mod, "find_macos_ide_pids", return_value=[606]), \
             mock.patch.object(self.mod, "find_standalone_agy_hubs", return_value=[]), \
             mock.patch.object(self.mod, "write_active_credential", side_effect=lambda _obj: partial_events.append("write-cred")), \
             mock.patch.object(self.mod.subprocess, "run", side_effect=fake_partial_run), \
             mock.patch.object(sys, "argv", ["agy-acct", "use", "work", "--restart-app", "--json"]), \
             contextlib.redirect_stdout(buf_partial):
            rc_partial = self.mod.main()
        self.assertEqual(rc_partial, 1)
        self.assertEqual(partial_events, ["quit-app2", "quit-ide-fail", "write-cred", "open-app2"])
        res_partial = json.loads(buf_partial.getvalue())
        self.assertFalse(res_partial["ok"])
        self.assertTrue(res_partial["credential_written"])
        self.assertEqual(res_partial["reopen_status"], "quit-failed")

    def test_ide_detection_trusted_binaries_and_standalone_hub_filtering(self) -> None:
        # Build fake Antigravity IDE.app bundle in temp dir
        fake_ide = self.tmp_path / "Antigravity IDE.app"
        exe_path = fake_ide / "Contents" / "MacOS" / "Electron"
        exe_path.parent.mkdir(parents=True)
        exe_path.write_text("#!/bin/sh\n", encoding="utf-8")
        os.chmod(exe_path, 0o755)
        ls_path = fake_ide / "Contents" / "Resources" / "bin" / "language_server"
        ls_path.parent.mkdir(parents=True)
        ls_path.write_text("#!/bin/sh\n", encoding="utf-8")
        os.chmod(ls_path, 0o755)
        with (fake_ide / "Contents" / "Info.plist").open("wb") as fh:
            plistlib.dump({"CFBundleExecutable": "Electron", "CFBundleShortVersionString": "2.10.0"}, fh)
        prod_path = fake_ide / "Contents" / "Resources" / "app" / "product.json"
        prod_path.parent.mkdir(parents=True)
        prod_path.write_text(json.dumps({"version": "1.107.0", "ideVersion": "2.10.0"}), encoding="utf-8")

        info_new = self.mod.read_macos_ide_info(fake_ide)
        self.assertTrue(info_new["installed"])
        self.assertEqual(info_new["ide_version"], "2.10.0")
        self.assertTrue(info_new["shares_login"])
        self.assertEqual(info_new["executable"], str(exe_path))
        self.assertIn(str(ls_path), info_new["language_servers"])

        prod_path.write_text(json.dumps({"ideVersion": "2.5.9"}), encoding="utf-8")
        info_old = self.mod.read_macos_ide_info(fake_ide)
        self.assertFalse(info_old["shares_login"])

        with mock.patch.object(self.mod, "IDE_APP_PATH", fake_ide):
            trusted = self.mod._trusted_agy_binaries()
        self.assertIn(str(exe_path), trusted)
        self.assertIn(str(ls_path), trusted)

        # Standalone vs child hub classification for both ~/.local/bin/agy and ~/.gemini/bin/agy
        fake_ps = "\n".join([
            f" 1001     1 {self.tmp_path}/.local/bin/agy --hub --app_data_dir=antigravity",
            f" 1002     1 {self.tmp_path}/.gemini/bin/agy --hub --app_data_dir antigravity",
            f" 1003   788 {self.tmp_path}/.local/bin/agy --hub --app_data_dir=antigravity",
            f" 1004     1 {self.tmp_path}/.local/bin/agy --version",
        ])
        with mock.patch.object(self.mod.subprocess, "run", return_value=subprocess.CompletedProcess(["ps"], 0, fake_ps, "")), \
             mock.patch.object(self.mod, "_get_process_cwd", return_value=str(self.tmp_path)):
            hubs = self.mod.find_standalone_agy_hubs()
        by_pid = {h["pid"]: h for h in hubs}
        self.assertEqual(sorted(by_pid.keys()), [1001, 1002, 1003])
        self.assertTrue(by_pid[1001]["standalone"])
        self.assertTrue(by_pid[1002]["standalone"])
        self.assertFalse(by_pid[1003]["standalone"])

        # Keychain ACL hardening uses stdin (`security -i`) and includes -T flags
        seen_cmds: list[tuple[list[str], str | None]] = []

        def fake_sec(cmd, *args, **kwargs):
            seen_cmds.append((cmd, kwargs.get("input")))
            return subprocess.CompletedProcess(cmd, 0, "", "")

        with mock.patch.object(self.mod, "IDE_APP_PATH", fake_ide), \
             mock.patch.object(self.mod.subprocess, "run", side_effect=fake_sec):
            self.mod._write_keychain_direct({"id_token_email": "work@example.com", "token": {"refresh_token": "secret-rt"}}, harden_acl=True)
        sec_i_calls = [(c, inp) for c, inp in seen_cmds if c == ["/usr/bin/security", "-i"]]
        self.assertEqual(len(sec_i_calls), 1)
        self.assertNotIn("secret-rt", " ".join(sec_i_calls[0][0]))
        self.assertIn(f'-T "{exe_path}"', sec_i_calls[0][1] or "")

    def test_daemon_hub_loopback_rpc_status_busy_guard_and_tier_cache(self) -> None:
        self._seed_accounts()
        csrf_secret = "csrf-super-secret-token-never-log"
        rpc_state = {
            "status_code": 200,
            "running": 1,
            "email": "work@example.com",
            "tier_id": "g1-ultra-tier",
            "tier_name": "Google AI Ultra",
            "plan_name": "Ultra",
            "seen_headers": [],
        }

        class MockHubHandler(http.server.BaseHTTPRequestHandler):
            def log_message(self, format, *args):
                return

            def do_POST(self):
                rpc_state["seen_headers"].append((
                    self.path,
                    self.headers.get("Connect-Protocol-Version"),
                    self.headers.get("x-codeium-csrf-token"),
                ))
                if self.headers.get("x-codeium-csrf-token") != csrf_secret:
                    self.send_response(403)
                    self.end_headers()
                    return
                if rpc_state["status_code"] != 200:
                    self.send_response(rpc_state["status_code"])
                    self.end_headers()
                    return
                if self.path.endswith("/GetUserStatus"):
                    body = {
                        "userStatus": {
                            "email": rpc_state["email"],
                            "userTier": {"id": rpc_state["tier_id"], "name": rpc_state["tier_name"]},
                            "planStatus": {"planInfo": {"planName": rpc_state["plan_name"]}},
                        }
                    }
                elif self.path.endswith("/GetAllCascadeTrajectories"):
                    summaries = {"t-idle": {"status": "CASCADE_RUN_STATUS_IDLE"}}
                    for i in range(rpc_state["running"]):
                        summaries[f"t-run-{i}"] = {"status": "CASCADE_RUN_STATUS_RUNNING"}
                    body = {"trajectorySummaries": summaries}
                else:
                    self.send_response(404)
                    self.end_headers()
                    return
                raw = json.dumps(body).encode("utf-8")
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(raw)))
                self.end_headers()
                self.wfile.write(raw)

        class ReusableTCPServer(socketserver.ThreadingMixIn, http.server.HTTPServer):
            daemon_threads = True

        server = ReusableTCPServer(("127.0.0.1", 0), MockHubHandler)
        port = server.server_address[1]
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            self.mod.APP2_DAEMON_DIR.mkdir(parents=True, exist_ok=True)
            # Dead PID file -> skipped cleanly
            self.mod.write_secret_json(
                self.mod.APP2_DAEMON_DIR / "hub_dead.json",
                {"pid": 99999999, "httpPort": port, "csrfToken": csrf_secret},
            )
            # World-readable file -> skipped cleanly
            bad_perm = self.mod.APP2_DAEMON_DIR / "hub_badperm.json"
            bad_perm.write_text(json.dumps({"pid": os.getpid(), "httpPort": port, "csrfToken": csrf_secret}), encoding="utf-8")
            os.chmod(bad_perm, 0o644)
            # Valid 0600 live hub file
            self.mod.write_secret_json(
                self.mod.APP2_DAEMON_DIR / "hub_live.json",
                {"pid": os.getpid(), "httpPort": port, "csrfToken": csrf_secret},
            )

            live_tok = {"auth_method": "consumer", "id_token_email": "work@example.com", "token": {"refresh_token": "rt-work"}}
            self.mod.write_secret_json(self.mod.ACTIVE_TOKEN_FILE, live_tok)
            self.mod.write_secret_json(self.mod.APP2_TOKEN_FILE, live_tok)

            with mock.patch.object(self.mod, "_validate_hub_process", side_effect=lambda p: p == os.getpid()), \
                 mock.patch.object(self.mod, "is_macos", return_value=True), \
                 mock.patch.object(self.mod, "read_keychain_with_status", return_value=(live_tok, None)), \
                 mock.patch.object(self.mod, "find_macos_antigravity_pids", return_value=[777]), \
                 mock.patch.object(self.mod, "find_macos_ide_pids", return_value=[888]), \
                 mock.patch.object(self.mod, "read_macos_ide_info", return_value={"installed": True, "ide_version": "2.10.0", "shares_login": True, "executable": "/x", "language_servers": []}), \
                 mock.patch.object(self.mod, "find_standalone_agy_hubs", return_value=[]):
                st_buf = io.StringIO()
                with contextlib.redirect_stdout(st_buf):
                    rc = self.mod.cmd_status(type("A", (), {"json": True})())
                self.assertEqual(rc, 0)
                raw_json = st_buf.getvalue()
                self.assertNotIn(csrf_secret, raw_json)
                st = json.loads(raw_json)
                self.assertEqual(st["ide_pids"], [888])
                self.assertEqual(st["ide_version"], "2.10.0")
                self.assertEqual(st["hub_pids"], [os.getpid()])
                self.assertEqual(st["live_hub_email"], "work@example.com")
                self.assertEqual(st["live_hub_tier"], "ultra")
                self.assertEqual(st["live_hub_tier_name"], "Google AI Ultra")
                self.assertEqual(st["active_trajectories"], 1)
                self.assertTrue(st["client_busy"])
                self.assertTrue(st["identity_confirmed"])

                # Verify hub tier was cached into .meta.json and surfaced by list --json
                meta = self.mod.load_meta()
                self.assertEqual(meta["work"]["hub_tier"], "ultra")
                list_buf = io.StringIO()
                with mock.patch.object(self.mod, "read_active_credential", return_value=live_tok), \
                     contextlib.redirect_stdout(list_buf):
                    self.assertEqual(self.mod.cmd_list(type("A", (), {"json": True})()), 0)
                by_alias = {x["alias"]: x for x in json.loads(list_buf.getvalue())}
                self.assertEqual(by_alias["work"]["tier"], "ultra")
                self.assertEqual(by_alias["work"]["tier_label"], "Ultra")
                self.assertEqual(by_alias["work"]["tier_source"], "hub")

                # Busy guard MUST skip quitting when active_trajectories > 0
                with mock.patch.object(self.mod, "_process_uses_antigravity_app", return_value=False):
                    self.assertEqual(self.mod.restart_macos_antigravity_app(), "skipped-busy-hub")

                # Fail-closed: unreachable live hub RPC MUST also return skipped-busy-hub
                rpc_state["status_code"] = 500
                with mock.patch.object(self.mod, "_process_uses_antigravity_app", return_value=False):
                    hub_probe = self.mod.probe_live_hub()
                    self.assertTrue(hub_probe["client_busy"])
                    self.assertTrue(hub_probe["rpc_unreachable"])
                    self.assertEqual(self.mod.restart_macos_antigravity_app(), "skipped-busy-hub")

                # Idle live hub (0 running trajectories) -> client_busy == False
                rpc_state["status_code"] = 200
                rpc_state["running"] = 0
                hub_idle = self.mod.probe_live_hub()
                self.assertFalse(hub_idle["client_busy"])
                self.assertEqual(hub_idle["active_trajectories"], 0)
        finally:
            server.shutdown()
            server.server_close()

    def test_canonical_pool_tagging_and_dedicated_pool_isolation(self) -> None:
        raw_payload = {
            "status": "SUCCESS",
            "command": {
                "name": "usage",
                "data": {
                    "groups": [
                        {
                            "name": "Gemini Models",
                            "buckets": [
                                {"id": "gemini-argon-weekly", "name": "Argon Weekly", "window": "weekly", "remaining_fraction": 1.0, "reset_time": None, "description": ""},
                                {"id": "gemini-carbon-5h", "name": "Carbon 5h", "window": "5h", "remaining_fraction": 0.0, "reset_time": "2026-12-27T01:00:00Z", "description": "used"},
                                {"id": "gemini-weekly", "name": "Weekly Limit", "window": "weekly", "remaining_fraction": 0.4, "reset_time": "2026-12-28T00:00:00Z", "description": "used"},
                                {"id": "gemini-5h", "name": "Five Hour", "window": "5h", "remaining_fraction": 0.8, "reset_time": "2026-12-27T05:00:00Z", "description": "used"},
                            ],
                        },
                        {
                            "name": "Claude and GPT models",
                            "buckets": [
                                {"id": "3p-weekly", "name": "Weekly", "window": "weekly", "remaining_fraction": 0.9, "reset_time": None, "description": "used"},
                            ],
                        },
                        {
                            "name": "Experimental",
                            "buckets": [
                                {"id": "misc-bucket", "name": "Misc", "window": "daily", "remaining_fraction": 0.5},
                            ],
                        },
                    ]
                },
            },
        }
        groups = self.mod._normalize_usage(raw_payload)
        assert groups is not None
        pools = {b["id"]: b["pool"] for g in groups for b in g["buckets"]}
        self.assertEqual(pools["gemini-argon-weekly"], "gemini-dedicated")
        self.assertEqual(pools["gemini-carbon-5h"], "gemini-dedicated")
        self.assertEqual(pools["gemini-weekly"], "gemini-shared")
        self.assertEqual(pools["gemini-5h"], "gemini-shared")
        self.assertEqual(pools["3p-weekly"], "claude-gpt")
        self.assertEqual(pools["misc-bucket"], "other")

        entry = {"alias": "iso", "ok": True, "stale": False, "groups": groups}
        # Shared Gemini weekly MUST pick gemini-weekly (0.4), NOT gemini-argon-weekly (1.0 Ready)!
        weekly = self.mod._gemini_weekly_bucket(entry)
        assert weekly is not None
        self.assertEqual(weekly["id"], "gemini-weekly")
        self.assertFalse(self.mod._is_gemini_ready(entry))
        self.assertFalse(self.mod._is_gemini_weekly_ready(entry))
        # Shared effective fraction MUST ignore 0.0 gemini-carbon-5h dedicated bucket
        self.assertAlmostEqual(self.mod._quota_group_effective_fraction(entry, "gemini"), 0.4)

    def test_tier_detection_pro_first_7_tier_cd_sort_and_ready_scope(self) -> None:
        # 1. Structural & precedence tier detection
        pro_entry = self._make_quota_entry("p", gem_weekly_rf=0.5, gem_5h_rf=0.8, claude_rf=0.9)
        free_entry = {
            "alias": "f", "ok": True, "stale": False,
            "groups": [{
                "name": "Gemini Models",
                "buckets": [{"id": "gemini-weekly", "window": "weekly", "pool": "gemini-shared", "remaining_fraction": 0.5, "disabled": False, "description": "used", "reset_time": "2026-12-28T00:00:00Z"}],
            }],
        }
        empty_entry = {"alias": "e", "ok": False, "stale": False, "groups": []}

        self.assertEqual(self.mod.infer_account_tier({}, pro_entry), ("pro", "Pro", "inferred"))
        self.assertEqual(self.mod.infer_account_tier({}, free_entry), ("free", "Free", "inferred"))
        self.assertEqual(self.mod.infer_account_tier({}, empty_entry), ("unknown", "", "none"))
        self.assertEqual(self.mod.infer_account_tier({"hub_tier": "ultra"}, free_entry), ("ultra", "Ultra", "hub"))
        self.assertEqual(self.mod.infer_account_tier({"hub_tier": "ultra", "tier_override": "free"}, pro_entry), ("free", "Free", "manual"))

        # 2. Exact 7-tier CD sorting with --pro-first
        def mk(alias, tier, disabled=False, **kw):
            e = self._make_quota_entry(alias, **kw)
            e["tier"] = tier
            e["disabled"] = disabled
            return e

        items = [
            mk("t7_dis_pro", "pro", disabled=True, gem_weekly_rf=0.9, gem_weekly_reset="2026-12-26T01:00:00Z"),
            mk("t6_err_pro", "pro", ok=False, error="timeout"),
            mk("t5_dep_free_same", "free", gem_weekly_rf=0.0, gem_weekly_reset="2026-12-28T00:00:00Z"),
            mk("t5_dep_pro_same", "pro", gem_weekly_rf=0.003, gem_weekly_reset="2026-12-28T00:00:00Z"),
            mk("t5_dep_free_soon", "free", gem_weekly_rf=0.0, gem_weekly_reset="2026-12-27T00:00:00Z"),
            mk("t4_free_ready", "free", gem_weekly_rf=1.0, gem_weekly_reset=None, gem_weekly_desc=""),
            mk("t3_free_cd", "free", gem_weekly_rf=0.5, gem_weekly_reset="2026-12-27T01:00:00Z"),
            mk("t2_pro_ready", "pro", gem_weekly_rf=1.0, gem_weekly_reset=None, gem_weekly_desc=""),
            mk("t1_ultra_cd_later", "ultra", gem_weekly_rf=0.8, gem_weekly_reset="2026-12-29T00:00:00Z"),
            mk("t1_pro_cd_early", "pro", gem_weekly_rf=0.3, gem_weekly_reset="2026-12-27T12:00:00Z"),
        ]
        ordered_pf = [a["alias"] for a in self.mod._sort_quota_accounts(items, sort_mode="cd", pro_first=True)]
        self.assertEqual(
            ordered_pf,
            [
                "t1_pro_cd_early",
                "t1_ultra_cd_later",
                "t2_pro_ready",
                "t3_free_cd",
                "t4_free_ready",
                "t5_dep_free_soon",
                "t5_dep_pro_same",
                "t5_dep_free_same",
                "t6_err_pro",
                "t7_dis_pro",
            ],
        )

        # Without pro_first: Free earlier CD beats Pro later CD, disabled still last
        ordered_no_pf = [a["alias"] for a in self.mod._sort_quota_accounts(items, sort_mode="cd", pro_first=False)]
        self.assertEqual(ordered_no_pf[0], "t3_free_cd")
        self.assertEqual(ordered_no_pf[-1], "t7_dis_pro")

        # Non-cd sort modes with pro_first=True: Paid before Free, disabled at bottom
        ordered_name_pf = [a["alias"] for a in self.mod._sort_quota_accounts(items, sort_mode="name", pro_first=True)]
        self.assertEqual(ordered_name_pf[-1], "t7_dis_pro")
        paid_idx = [i for i, a in enumerate(ordered_name_pf[:-1]) if a in ("t1_pro_cd_early", "t1_ultra_cd_later", "t2_pro_ready", "t5_dep_pro_same", "t6_err_pro")]
        free_idx = [i for i, a in enumerate(ordered_name_pf[:-1]) if a in ("t3_free_cd", "t4_free_ready", "t5_dep_free_soon", "t5_dep_free_same")]
        self.assertLess(max(paid_idx), min(free_idx))

        # 3. --ready-scope gemini vs any (CLI integration with quota cache)
        now_dt = dt.datetime.now(dt.timezone.utc)
        now_iso = now_dt.isoformat()
        full_weekly_reset = (now_dt + dt.timedelta(days=7, seconds=2)).strftime("%Y-%m-%dT%H:%M:%SZ")
        full_5h_reset = (now_dt + dt.timedelta(hours=5, seconds=2)).strftime("%Y-%m-%dT%H:%M:%SZ")
        self._seed_quota_account("gem_ready", "gem_ready@example.com", "rt-gr")
        self._seed_quota_account("claude_only_ready", "claude_only_ready@example.com", "rt-cr")
        self._seed_quota_account("paused_ready", "paused_ready@example.com", "rt-pr")
        self.mod.save_meta({"paused_ready": {"email": "paused_ready@example.com", "disabled": True}})
        cache_accts = {}
        for alias, rt, gw_rf, gw_reset, gw_desc, h_rf, h_reset, h_desc, c_rf in [
            ("gem_ready", "rt-gr", 1.0, full_weekly_reset, "", 1.0, full_5h_reset, "", 0.3),
            ("claude_only_ready", "rt-cr", 0.4, "2026-12-28T00:00:00Z", "used", 0.5, "2026-12-27T05:00:00Z", "used", 1.0),
            ("paused_ready", "rt-pr", 1.0, full_weekly_reset, "", 1.0, full_5h_reset, "", 1.0),
        ]:
            obj = {"auth_method": "consumer", "id_token_email": f"{alias}@example.com", "token": {"refresh_token": rt}}
            e = self._make_quota_entry(
                alias,
                gem_weekly_rf=gw_rf,
                gem_weekly_reset=gw_reset,
                gem_weekly_desc=gw_desc,
                gem_5h_rf=h_rf,
                gem_5h_reset=h_reset,
                gem_5h_desc=h_desc,
                claude_rf=c_rf,
                fetched_at=now_iso,
            )
            e["rt_hash"] = self.mod.token_hash(obj)
            cache_accts[alias] = e
        self.mod._save_quota_cache({"accounts": cache_accts})

        with mock.patch.object(self.mod, "read_active_credential", return_value=None):
            b_gem = io.StringIO()
            with mock.patch.object(sys, "argv", ["agy-acct", "quota", "--ready-only", "--json"]), contextlib.redirect_stdout(b_gem):
                self.assertEqual(self.mod.main(), 0)
            self.assertEqual([a["alias"] for a in json.loads(b_gem.getvalue())["accounts"]], ["gem_ready"])

            b_any = io.StringIO()
            with mock.patch.object(sys, "argv", ["agy-acct", "quota", "--ready-only", "--ready-scope", "any", "--json"]), contextlib.redirect_stdout(b_any):
                self.assertEqual(self.mod.main(), 0)
            self.assertEqual([a["alias"] for a in json.loads(b_any.getvalue())["accounts"]], ["claude_only_ready", "gem_ready"])

    def test_quota_live_token_rotation_writes_back(self) -> None:
        log_path = self.tmp_path / "agy_calls.jsonl"
        self._install_fake_agy(log_path)
        self._seed_quota_account("acctrotlive", "rotate@example.com", "rt-old-live")
        self.mod.save_meta({"acctrotlive": {"email": "rotate@example.com", "note": "Keep my note", "tier_override": "pro"}})
        live_tok = {"auth_method": "consumer", "id_token_email": "rotate@example.com", "token": {"refresh_token": "rt-old-live"}}
        self.mod.write_secret_json(self.mod.ACTIVE_TOKEN_FILE, live_tok)

        buf = io.StringIO()
        with mock.patch.object(self.mod, "is_macos", return_value=False), \
             mock.patch.object(sys, "argv", ["agy-acct", "quota", "--json"]), \
             contextlib.redirect_stdout(buf):
            rc = self.mod.main()

        self.assertEqual(rc, 0)
        acct = json.loads(buf.getvalue())["accounts"][0]
        self.assertEqual(acct["source"], "live")
        self.assertTrue(acct["token_rotated"])
        saved = json.loads((self.mod.ACCOUNTS_DIR / "acctrotlive.json").read_text(encoding="utf-8"))
        self.assertEqual(saved["token"]["refresh_token"], "rt-rotated")
        # Metadata must be preserved across rotation write-back
        meta = self.mod.load_meta()
        self.assertEqual(meta["acctrotlive"]["note"], "Keep my note")
        self.assertEqual(meta["acctrotlive"]["tier_override"], "pro")

    def test_meta_governance_and_non_secret_config_export_import(self) -> None:
        self._seed_accounts()
        # Add hosts config first
        self.mod.cmd_init(type("A", (), {
            "non_interactive": True,
            "self_host": "macbook",
            "hosts": "macbook,devbox",
            "launchd_label": None,
        })())
        self.mod.cmd_hosts(type("A", (), {"hosts_cmd": "add", "name": "devbox", "ssh_target": "devbox-ssh", "alias": "db"})())

        # Update meta via CLI
        buf1 = io.StringIO()
        with mock.patch.object(sys, "argv", ["agy-acct", "meta", "work", "--note", "Primary Pro", "--disable", "--tier", "ultra", "--json"]), \
             contextlib.redirect_stdout(buf1):
            self.assertEqual(self.mod.main(), 0)
        m1 = json.loads(buf1.getvalue())
        self.assertEqual(m1["alias"], "work")
        self.assertEqual(m1["note"], "Primary Pro")
        self.assertTrue(m1["disabled"])
        self.assertEqual(m1["tier"], "ultra")
        self.assertEqual(m1["tier_label"], "Ultra")
        self.assertEqual(m1["tier_source"], "manual")
        self.assertEqual(m1["tier_override"], "ultra")

        # Verify cmd_save preserves note/disabled/tier_override
        tok_w = {"auth_method": "consumer", "id_token_email": "work@example.com", "token": {"refresh_token": "rt-work-2"}}
        with mock.patch.object(self.mod, "is_macos", return_value=False), \
             mock.patch.object(self.mod, "read_active_credential", return_value=tok_w):
            self.assertEqual(self.mod.cmd_save(type("A", (), {"alias": "work", "email": None, "json": False})()), 0)
        meta_after_save = self.mod.load_meta()["work"]
        self.assertEqual(meta_after_save["note"], "Primary Pro")
        self.assertTrue(meta_after_save["disabled"])
        self.assertEqual(meta_after_save["tier_override"], "ultra")

        # Export non-secret config to file and verify ZERO secrets
        export_path = self.tmp_path / "exported-config.json"
        with mock.patch.object(sys, "argv", ["agy-acct", "config-export", "--output", str(export_path)]), \
             contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(self.mod.main(), 0)
        exported_text = export_path.read_text(encoding="utf-8")
        for forbidden in ("refresh_token", "rt-work", "rt-personal", "rt-backup", "work@example.com", "access_token"):
            self.assertNotIn(forbidden, exported_text)
        exported = json.loads(exported_text)
        self.assertEqual(exported["schema_version"], 1)
        self.assertEqual(exported["config"]["self_host"], "macbook")
        self.assertEqual(exported["account_meta"]["work"], {"note": "Primary Pro", "disabled": True, "tier_override": "ultra"})

        # Reset config & meta, then import and verify restoration without touching tokens
        self.mod.config_file_path().unlink()
        self.mod.save_meta({"work": {"email": "work@example.com", "updated_at": "2026-12-01T00:00:00Z"}})
        imp_buf = io.StringIO()
        with mock.patch.object(sys, "argv", ["agy-acct", "config-import", str(export_path), "--json"]), \
             contextlib.redirect_stdout(imp_buf):
            self.assertEqual(self.mod.main(), 0)
        imp_res = json.loads(imp_buf.getvalue())
        self.assertTrue(imp_res["ok"])
        self.assertEqual(self.mod.load_config()["hosts"], ["macbook", "devbox"])
        self.assertEqual(self.mod.load_config()["ssh_targets"]["devbox"], "devbox-ssh")
        restored_meta = self.mod.load_meta()["work"]
        self.assertEqual(restored_meta["note"], "Primary Pro")
        self.assertTrue(restored_meta["disabled"])
        self.assertEqual(restored_meta["tier_override"], "ultra")
        self.assertEqual(restored_meta["email"], "work@example.com")
        # Token file remains untouched
        self.assertEqual(
            json.loads((self.mod.ACCOUNTS_DIR / "work.json").read_text(encoding="utf-8"))["token"]["refresh_token"],
            "rt-work-2",
        )

        # Clear note, re-enable, reset tier to auto
        buf2 = io.StringIO()
        with mock.patch.object(sys, "argv", ["agy-acct", "meta", "work", "--note", "", "--enable", "--tier", "auto", "--json"]), \
             contextlib.redirect_stdout(buf2):
            self.assertEqual(self.mod.main(), 0)
        m2 = json.loads(buf2.getvalue())
        self.assertEqual(m2["note"], "")
        self.assertFalse(m2["disabled"])
        self.assertIsNone(m2["tier_override"])

        # Invalid schema_version rejected with exit code 2
        bad_file = self.tmp_path / "bad-export.json"
        bad_file.write_text(json.dumps({"schema_version": 99}), encoding="utf-8")
        with mock.patch.object(sys, "argv", ["agy-acct", "config-import", str(bad_file)]), \
             contextlib.redirect_stderr(io.StringIO()):
            self.assertEqual(self.mod.main(), 2)

    @staticmethod
    def _pb_varint(val: int) -> bytes:
        out = bytearray()
        v = int(val)
        while True:
            b = v & 0x7F
            v >>= 7
            if v:
                out.append(b | 0x80)
            else:
                out.append(b)
                return bytes(out)

    def _pb_field_varint(self, fnum: int, val: int) -> bytes:
        return self._pb_varint((fnum << 3) | 0) + self._pb_varint(val)

    def _pb_field_bytes(self, fnum: int, data: bytes) -> bytes:
        return self._pb_varint((fnum << 3) | 2) + self._pb_varint(len(data)) + data

    def _make_pb_duration(self, ms: float) -> bytes:
        secs = int(ms // 1000)
        nanos = int(round((ms - secs * 1000) * 1_000_000))
        return self._pb_field_varint(1, secs) + self._pb_field_varint(2, nanos)

    def _make_pb_gen_metadata(
        self,
        *,
        step_uuid: str,
        model: str,
        inp: int,
        out: int,
        cache_read: int,
        ttft_ms: float,
        stream_ms: float,
    ) -> bytes:
        usage = b""
        if inp:
            usage += self._pb_field_varint(2, inp)
        if out:
            usage += self._pb_field_varint(3, out)
        if cache_read:
            usage += self._pb_field_varint(5, cache_read)
        inner = (
            self._pb_field_bytes(4, usage)
            + self._pb_field_bytes(11, self._make_pb_duration(ttft_ms))
            + self._pb_field_bytes(12, self._make_pb_duration(stream_ms))
            + self._pb_field_bytes(19, model.encode("utf-8"))
        )
        return self._pb_field_bytes(1, inner) + self._pb_field_bytes(4, step_uuid.encode("utf-8"))

    def _make_pb_step_metadata(self, *, step_uuid: str, ts_secs: int) -> bytes:
        ts_pb = self._pb_field_varint(1, ts_secs)
        return self._pb_field_bytes(1, ts_pb) + self._pb_field_bytes(12, step_uuid.encode("utf-8"))

    def test_offline_stats_sqlite_wal_protobuf_and_cache(self) -> None:
        conv_dir = self.mod.CONVERSATIONS_DIR
        conv_dir.mkdir(parents=True, exist_ok=True)
        now_ts = int(dt.datetime.now(dt.timezone.utc).timestamp())
        old_ts = now_ts - 15 * 86400

        # DB 1: WAL mode with active uncommitted frames in -wal (must be read via temp copy, NEVER modified)
        db1 = conv_dir / "conv_recent.db"
        conn1 = sqlite3.connect(str(db1))
        conn1.execute("PRAGMA journal_mode=WAL")
        conn1.execute("PRAGMA wal_autocheckpoint=0")
        conn1.execute("CREATE TABLE steps (idx INTEGER PRIMARY KEY, step_type TEXT, metadata BLOB)")
        conn1.execute("CREATE TABLE gen_metadata (idx INTEGER PRIMARY KEY, data BLOB)")
        u1 = "11111111-1111-1111-1111-111111111111"
        u2 = "22222222-2222-2222-2222-222222222222"
        u_tool = "33333333-3333-3333-3333-333333333333"
        u_empty = "44444444-4444-4444-4444-444444444444"
        conn1.execute("INSERT INTO steps VALUES (0, 'PLANNER_RESPONSE', ?)", (self._make_pb_step_metadata(step_uuid=u1, ts_secs=now_ts - 100),))
        conn1.execute("INSERT INTO steps VALUES (1, 'PLANNER_RESPONSE', ?)", (self._make_pb_step_metadata(step_uuid=u2, ts_secs=now_ts - 50),))
        conn1.execute("INSERT INTO steps VALUES (2, 'TOOL_CALL', ?)", (self._make_pb_step_metadata(step_uuid=u_tool, ts_secs=now_ts - 40),))
        conn1.execute("INSERT INTO steps VALUES (3, 'PLANNER_RESPONSE', ?)", (self._make_pb_step_metadata(step_uuid=u_empty, ts_secs=now_ts - 30),))
        conn1.execute("INSERT INTO gen_metadata VALUES (0, ?)", (self._make_pb_gen_metadata(step_uuid=u1, model="gemini-4-neon", inp=2000, out=200, cache_read=8000, ttft_ms=1000.0, stream_ms=1000.0),))
        conn1.execute("INSERT INTO gen_metadata VALUES (1, ?)", (self._make_pb_gen_metadata(step_uuid=u2, model="claude-opus-5-5-medium", inp=1000, out=100, cache_read=9000, ttft_ms=2000.0, stream_ms=1000.0),))
        conn1.execute("INSERT INTO gen_metadata VALUES (2, ?)", (self._make_pb_gen_metadata(step_uuid=u_tool, model="gemini-4-neon", inp=9999, out=999, cache_read=0, ttft_ms=500.0, stream_ms=500.0),))
        conn1.execute("INSERT INTO gen_metadata VALUES (3, ?)", (self._make_pb_gen_metadata(step_uuid=u_empty, model="unknown", inp=0, out=0, cache_read=0, ttft_ms=0.0, stream_ms=0.0),))
        conn1.commit()
        # Keep a reader connection open briefly or verify -wal exists with data before closing without checkpoint
        wal1 = Path(f"{db1}-wal")
        self.assertTrue(wal1.exists() and wal1.stat().st_size > 0)

        # DB 2: 15 days old (outside 7d, inside 30d) without steps table (schema fallback!)
        db2 = conv_dir / "conv_15d.db"
        conn2 = sqlite3.connect(str(db2))
        conn2.execute("CREATE TABLE gen_metadata (idx INTEGER PRIMARY KEY, data BLOB)")
        conn2.execute("INSERT INTO gen_metadata VALUES (0, ?)", (self._make_pb_gen_metadata(step_uuid="55555555-5555-5555-5555-555555555555", model="gemini-4-neon", inp=500, out=50, cache_read=1500, ttft_ms=1500.0, stream_ms=500.0),))
        conn2.commit()
        conn2.close()
        os.utime(db2, (old_ts, old_ts))

        # DB 3: corrupt non-SQLite file (must be skipped cleanly)
        (conv_dir / "corrupt.db").write_bytes(b"not a sqlite db")

        try:
            # Snapshot exact mtime_ns/size of DB 1 + WAL before running stats
            pre_stats = {
                p.name: (p.stat().st_mtime_ns, p.stat().st_size)
                for p in (db1, wal1)
                if p.exists()
            }

            buf7 = io.StringIO()
            with mock.patch.object(sys, "argv", ["agy-acct", "stats", "--days", "7", "--json"]), \
                 contextlib.redirect_stdout(buf7):
                self.assertEqual(self.mod.main(), 0)
            rep7 = json.loads(buf7.getvalue())
            self.assertEqual(rep7["version"], self.mod.__version__)
            self.assertEqual(rep7["days"], "7")
            self.assertEqual(rep7["conversations_scanned"], 1)
            self.assertEqual(rep7["generations_count"], 2)
            self.assertEqual(rep7["total_input_tokens"], 3000)
            self.assertEqual(rep7["total_output_tokens"], 300)
            self.assertEqual(rep7["total_cache_read_tokens"], 17000)
            # cache_hit_rate = 17000 / (3000 + 17000) = 0.85
            self.assertAlmostEqual(rep7["cache_hit_rate"], 0.85, places=4)
            # median([1000, 2000]) = 1500.0, median([200.0, 100.0]) = 150.0
            self.assertAlmostEqual(rep7["median_ttft_ms"], 1500.0, places=1)
            self.assertAlmostEqual(rep7["median_tok_per_sec"], 150.0, places=1)
            self.assertEqual(len(rep7["models"]), 2)

            # Verify source DB + WAL were NOT modified
            post_stats = {
                p.name: (p.stat().st_mtime_ns, p.stat().st_size)
                for p in (db1, wal1)
                if p.exists()
            }
            self.assertEqual(pre_stats, post_stats)

            # Second run MUST hit incremental cache without rescanning db1
            self.assertTrue(self.mod.stats_cache_path().exists())
            with mock.patch.object(self.mod, "_scan_conversation_db", side_effect=AssertionError("should use cache")):
                rep7_cached = self.mod.collect_local_stats(days="7")
            self.assertEqual(rep7_cached["generations_count"], 2)

            # --days 30 includes DB 2
            buf30 = io.StringIO()
            with mock.patch.object(sys, "argv", ["agy-acct", "stats", "--days", "30", "--json"]), \
                 contextlib.redirect_stdout(buf30):
                self.assertEqual(self.mod.main(), 0)
            rep30 = json.loads(buf30.getvalue())
            self.assertEqual(rep30["conversations_scanned"], 2)
            self.assertEqual(rep30["generations_count"], 3)
            self.assertEqual(rep30["total_input_tokens"], 3500)

            # Plain text output succeeds and has zero currency/pricing symbols
            buf_txt = io.StringIO()
            with mock.patch.object(sys, "argv", ["agy-acct", "stats", "--days", "all"]), \
                 contextlib.redirect_stdout(buf_txt):
                self.assertEqual(self.mod.main(), 0)
            txt = buf_txt.getvalue()
            self.assertIn("Offline Local Stats (all time)", txt)
            self.assertIn("gemini-4-neon", txt)
            self.assertNotIn("$", txt)
        finally:
            conn1.close()

    # --- v0.3.1 decoupled reset / full-window Ready tests ---

    def test_decoupled_reset_full_window_ready_detection_and_sort(self) -> None:
        base_dt = dt.datetime(2026, 12, 31, 0, 0, 0, tzinfo=dt.timezone.utc)
        base_iso = base_dt.isoformat()

        def iso_plus(**kw: int) -> str:
            return (base_dt + dt.timedelta(**kw)).strftime("%Y-%m-%dT%H:%M:%SZ")

        # 1. Direct _is_bucket_ready boundary checks (string & datetime fetched_at)
        self.assertTrue(self.mod._is_bucket_ready(
            {"window": "weekly", "remaining_fraction": 1.0, "description": "", "reset_time": iso_plus(days=7, seconds=2)},
            fetched_at=base_iso,
        ))
        self.assertTrue(self.mod._is_bucket_ready(
            {"window": " Weekly ", "remaining_fraction": 1.0, "description": "", "reset_time": iso_plus(days=7, seconds=-600)},
            fetched_at=base_dt,
        ))
        self.assertFalse(self.mod._is_bucket_ready(
            {"window": "weekly", "remaining_fraction": 1.0, "description": "", "reset_time": iso_plus(days=7, seconds=-601)},
            fetched_at=base_iso,
        ))
        self.assertFalse(self.mod._is_bucket_ready(
            {"window": "weekly", "remaining_fraction": 1.0, "description": "", "reset_time": iso_plus(hours=21)},
            fetched_at=base_iso,
        ))
        self.assertTrue(self.mod._is_bucket_ready(
            {"window": "5h", "remaining_fraction": 1.0, "description": "", "reset_time": iso_plus(hours=5, seconds=2)},
            fetched_at=base_iso,
        ))
        self.assertTrue(self.mod._is_bucket_ready(
            {"window": " 5H ", "remaining_fraction": 1.0, "description": "", "reset_time": iso_plus(hours=5, seconds=-600)},
            fetched_at=base_dt.replace(tzinfo=None),  # naive datetime treated as UTC
        ))
        self.assertFalse(self.mod._is_bucket_ready(
            {"window": "5h", "remaining_fraction": 1.0, "description": "", "reset_time": iso_plus(hours=2)},
            fetched_at=base_iso,
        ))
        # Unparseable reset_time with known window + valid fetched_at -> False
        self.assertFalse(self.mod._is_bucket_ready(
            {"window": "weekly", "remaining_fraction": 1.0, "description": "", "reset_time": "not-a-date"},
            fetched_at=base_iso,
        ))
        # Omitted/whitespace reset_time -> True even with fetched_at present
        self.assertTrue(self.mod._is_bucket_ready(
            {"window": "weekly", "remaining_fraction": 1.0, "description": "used", "reset_time": "   "},
            fetched_at=base_iso,
        ))
        # Unknown window or absent fetched_at -> fallback True when description is empty
        self.assertTrue(self.mod._is_bucket_ready(
            {"window": "daily", "remaining_fraction": 1.0, "description": "", "reset_time": iso_plus(hours=2)},
            fetched_at=base_iso,
        ))
        self.assertTrue(self.mod._is_bucket_ready(
            {"window": "weekly", "remaining_fraction": 1.0, "description": "", "reset_time": iso_plus(hours=21)},
            fetched_at=None,
        ))
        # Non-empty description is never Ready even with full-window reset
        self.assertFalse(self.mod._is_bucket_ready(
            {"window": "weekly", "remaining_fraction": 1.0, "description": "used", "reset_time": iso_plus(days=7, seconds=2)},
            fetched_at=base_iso,
        ))

        # 2. End-to-end CLI with decoupled reset vs untouched Ready vs longer active CD
        log_path = self.tmp_path / "agy_decoupled_calls.jsonl"
        self._install_fake_agy(log_path)
        self._seed_quota_account("acctdecoupled", "decoupled@example.com", "rt-dec")
        self._seed_quota_account("acctready", "ready@example.com", "rt-rdy")

        buf_json = io.StringIO()
        with mock.patch.object(self.mod, "read_active_credential", return_value=None), \
             mock.patch.object(sys, "argv", ["agy-acct", "quota", "--sort", "cd", "--json"]), \
             contextlib.redirect_stdout(buf_json):
            self.assertEqual(self.mod.main(), 0)
        accts_list = json.loads(buf_json.getvalue())["accounts"]
        self.assertEqual([a["alias"] for a in accts_list], ["acctdecoupled", "acctready"])
        dec_buckets = accts_list[0]["groups"][0]["buckets"]
        rdy_buckets = accts_list[1]["groups"][0]["buckets"]
        self.assertFalse(dec_buckets[0]["ready"])
        self.assertFalse(dec_buckets[1]["ready"])
        self.assertTrue(rdy_buckets[0]["ready"])
        self.assertTrue(rdy_buckets[1]["ready"])

        # CLI text renders decoupled as 100% ↻<countdown>, NOT (Ready)
        buf_txt = io.StringIO()
        with mock.patch.object(self.mod, "read_active_credential", return_value=None), \
             mock.patch.object(sys, "argv", ["agy-acct", "quota", "--sort", "cd"]), \
             contextlib.redirect_stdout(buf_txt):
            self.assertEqual(self.mod.main(), 0)
        lines = [ln for ln in buf_txt.getvalue().splitlines() if ln.strip()]
        dec_line = next(ln for ln in lines if ln.startswith("acctdecoupled"))
        rdy_line = next(ln for ln in lines if ln.startswith("acctready"))
        self.assertNotIn("(Ready)", dec_line)
        self.assertRegex(dec_line, r"W 100% ↻(20h|21h)")
        self.assertRegex(dec_line, r"5h 100% ↻(1h|2h)")
        self.assertIn("W 100% (Ready)", rdy_line)
        self.assertIn("5h 100% (Ready)", rdy_line)

        # --ready-only excludes decoupled (both gemini and any scope)
        for extra in ([], ["--ready-scope", "any"]):
            buf_ro = io.StringIO()
            with mock.patch.object(self.mod, "read_active_credential", return_value=None), \
                 mock.patch.object(sys, "argv", ["agy-acct", "quota", "--ready-only", "--json", *extra]), \
                 contextlib.redirect_stdout(buf_ro):
                self.assertEqual(self.mod.main(), 0)
            self.assertEqual([a["alias"] for a in json.loads(buf_ro.getvalue())["accounts"]], ["acctready"])

        # Sorting: decoupled (21h CD, 100%) beats longer active CD (3d) and untouched Ready (Tier 2)
        items = [
            self._make_quota_entry("untouched", gem_weekly_rf=1.0, gem_weekly_reset=iso_plus(days=7, seconds=2), gem_weekly_desc="", fetched_at=base_iso),
            self._make_quota_entry("longer_cd", gem_weekly_rf=0.5, gem_weekly_reset=iso_plus(days=3), gem_weekly_desc="used", fetched_at=base_iso),
            self._make_quota_entry("decoupled", gem_weekly_rf=1.0, gem_weekly_reset=iso_plus(hours=21), gem_weekly_desc="", fetched_at=base_iso),
        ]
        self.assertEqual(
            [a["alias"] for a in self.mod._sort_quota_accounts(items, sort_mode="cd")],
            ["decoupled", "longer_cd", "untouched"],
        )

    def test_old_cached_ready_true_is_overridden_and_stale_fallback_preserves_fetched_at(self) -> None:
        now_dt = dt.datetime.now(dt.timezone.utc)
        now_iso = now_dt.isoformat()

        # 1. Old v0.3.0 quota.json cached "ready": True on a decoupled-reset bucket must be recomputed to False
        self._seed_quota_account("oldcache", "oldcache@example.com", "rt-oldcache")
        old_obj = {"auth_method": "consumer", "id_token_email": "oldcache@example.com", "token": {"refresh_token": "rt-oldcache"}}
        decoupled_reset = (now_dt + dt.timedelta(hours=21)).strftime("%Y-%m-%dT%H:%M:%SZ")
        five_hour_full = (now_dt + dt.timedelta(hours=5, seconds=2)).strftime("%Y-%m-%dT%H:%M:%SZ")
        self.mod._save_quota_cache({
            "accounts": {
                "oldcache": {
                    "alias": "oldcache",
                    "email": "oldcache@example.com",
                    "ok": True,
                    "source": "saved",
                    "fetched_at": now_iso,
                    "from_cache": False,
                    "stale": False,
                    "error": None,
                    "needs_login": False,
                    "token_rotated": False,
                    "rt_hash": self.mod.token_hash(old_obj),
                    "groups": [{
                        "name": "Gemini Models",
                        "buckets": [
                            {
                                "id": "gemini-weekly",
                                "name": "Weekly Limit Remaining",
                                "window": "weekly",
                                "pool": "gemini-shared",
                                "remaining_fraction": 1.0,
                                "reset_time": decoupled_reset,
                                "disabled": False,
                                "description": "",
                                "ready": True,  # stale v0.3.0 flag
                            },
                            {
                                "id": "gemini-5h",
                                "name": "Five Hour Limit Remaining",
                                "window": "5h",
                                "pool": "gemini-shared",
                                "remaining_fraction": 1.0,
                                "reset_time": five_hour_full,
                                "disabled": False,
                                "description": "",
                                "ready": True,
                            },
                        ],
                    }],
                }
            }
        })

        buf_json = io.StringIO()
        with mock.patch.object(self.mod, "read_active_credential", return_value=None), \
             mock.patch.object(sys, "argv", ["agy-acct", "quota", "oldcache", "--json"]), \
             contextlib.redirect_stdout(buf_json):
            self.assertEqual(self.mod.main(), 0)
        acct = json.loads(buf_json.getvalue())["accounts"][0]
        self.assertTrue(acct["from_cache"])
        buckets = acct["groups"][0]["buckets"]
        self.assertFalse(buckets[0]["ready"])
        self.assertTrue(buckets[1]["ready"])

        # 2. Stale fallback when live refresh fails MUST preserve prior fetched_at so Ready stays Ready
        log_path = self.tmp_path / "agy_stale_calls.jsonl"
        self._install_fake_agy(log_path)
        self._seed_quota_account("stalerdy", "expired@example.com", "rt-stale")
        stale_obj = {"auth_method": "consumer", "id_token_email": "expired@example.com", "token": {"refresh_token": "rt-stale"}}
        old_fetched_dt = now_dt - dt.timedelta(hours=2)
        old_fetched_iso = old_fetched_dt.isoformat()
        orig_weekly = (old_fetched_dt + dt.timedelta(days=7, seconds=2)).strftime("%Y-%m-%dT%H:%M:%SZ")
        orig_5h = (old_fetched_dt + dt.timedelta(hours=5, seconds=2)).strftime("%Y-%m-%dT%H:%M:%SZ")
        prev_entry = self._make_quota_entry(
            "stalerdy",
            gem_weekly_rf=1.0,
            gem_weekly_reset=orig_weekly,
            gem_weekly_desc="",
            gem_5h_rf=1.0,
            gem_5h_reset=orig_5h,
            gem_5h_desc="",
            fetched_at=old_fetched_iso,
        )
        prev_entry["rt_hash"] = self.mod.token_hash(stale_obj)
        self.mod._save_quota_cache({"accounts": {"stalerdy": prev_entry}})

        buf_stale = io.StringIO()
        with mock.patch.object(self.mod, "read_active_credential", return_value=None), \
             mock.patch.object(sys, "argv", ["agy-acct", "quota", "stalerdy", "--json"]), \
             contextlib.redirect_stdout(buf_stale):
            rc = self.mod.main()
        self.assertEqual(rc, 1)  # stale entry => non-zero exit
        stale_acct = json.loads(buf_stale.getvalue())["accounts"][0]
        self.assertTrue(stale_acct["stale"])
        self.assertEqual(stale_acct["fetched_at"], old_fetched_iso)
        stale_buckets = stale_acct["groups"][0]["buckets"]
        self.assertTrue(stale_buckets[0]["ready"])
        self.assertTrue(stale_buckets[1]["ready"])
        self.assertTrue(self.mod._is_gemini_weekly_ready(stale_acct))
        self.assertTrue(self.mod._is_gemini_ready(stale_acct))

        # Saved cache on disk also preserves old_fetched_iso and ready == True
        cached_on_disk = self.mod._load_quota_cache()["accounts"]["stalerdy"]
        self.assertEqual(cached_on_disk["fetched_at"], old_fetched_iso)
        self.assertTrue(cached_on_disk["groups"][0]["buckets"][0]["ready"])

    def test_ready_parity_bool_rf_padded_window_and_mixed_decoupled_weekly_ready_5h(self) -> None:
        base_dt = dt.datetime(2026, 12, 31, 0, 0, 0, tzinfo=dt.timezone.utc)
        base_iso = base_dt.isoformat()

        def iso_plus(**kw: int) -> str:
            return (base_dt + dt.timedelta(**kw)).strftime("%Y-%m-%dT%H:%M:%SZ")

        # Boolean remaining_fraction must never be coerced to 1.0 Ready
        self.assertFalse(self.mod._is_bucket_ready(
            {"window": "weekly", "remaining_fraction": True, "description": "", "reset_time": None},
            fetched_at=base_iso,
        ))
        self.assertFalse(self.mod._is_bucket_ready(
            {"window": "weekly", "remaining_fraction": False, "description": "", "reset_time": None},
            fetched_at=base_iso,
        ))

        # Whitespace-padded / mixed-case windows stay consistent across weekly lookup, sorting, and formatting
        padded_item = {
            "alias": "padded_dec",
            "ok": True,
            "stale": False,
            "fetched_at": base_iso,
            "groups": [{
                "name": "Gemini Models",
                "buckets": [
                    {
                        "id": "gemini-weekly",
                        "window": " Weekly ",
                        "pool": "gemini-shared",
                        "remaining_fraction": 1.0,
                        "reset_time": iso_plus(hours=21),
                        "disabled": False,
                        "description": "",
                    },
                    {
                        "id": "gemini-5h",
                        "window": " 5H ",
                        "pool": "gemini-shared",
                        "remaining_fraction": 1.0,
                        "reset_time": iso_plus(hours=5, seconds=2),
                        "disabled": False,
                        "description": "",
                    },
                ],
            }],
        }
        weekly_b = self.mod._gemini_weekly_bucket(padded_item)
        self.assertIsNotNone(weekly_b)
        self.assertFalse(self.mod._is_gemini_weekly_ready(padded_item))
        self.assertTrue(self.mod._is_gemini_ready(padded_item))  # 5h bucket is untouched Ready
        self.assertEqual(self.mod._gemini_cd_sort_key(padded_item, pro_first=False)[0], 1)  # Tier 1 active CD
        summary_txt = self.mod._format_quota_group_summary(
            padded_item["groups"][0],
            base_dt,
            fetched_at=base_iso,
        )
        self.assertIn("W 100% ↻21h0m", summary_txt)
        self.assertIn("5h 100% (Ready)", summary_txt)

        # Realistic decoupled-reset state: weekly decoupled (100% ↻21h), 5h untouched (100% Ready)
        mixed = self._make_quota_entry(
            "mixed_dec",
            gem_weekly_rf=1.0,
            gem_weekly_reset=iso_plus(hours=21),
            gem_weekly_desc="",
            gem_5h_rf=1.0,
            gem_5h_reset=iso_plus(hours=5, seconds=2),
            gem_5h_desc="",
            fetched_at=base_iso,
        )
        untouched = self._make_quota_entry(
            "untouched_all",
            gem_weekly_rf=1.0,
            gem_weekly_reset=iso_plus(days=7, seconds=2),
            gem_weekly_desc="",
            gem_5h_rf=1.0,
            gem_5h_reset=iso_plus(hours=5, seconds=2),
            gem_5h_desc="",
            fetched_at=base_iso,
        )
        longer = self._make_quota_entry(
            "longer_cd",
            gem_weekly_rf=0.5,
            gem_weekly_reset=iso_plus(days=3),
            gem_weekly_desc="used",
            gem_5h_rf=1.0,
            gem_5h_reset=iso_plus(hours=5, seconds=2),
            gem_5h_desc="",
            fetched_at=base_iso,
        )
        self.assertEqual(
            [a["alias"] for a in self.mod._sort_quota_accounts([untouched, longer, mixed], sort_mode="cd")],
            ["mixed_dec", "longer_cd", "untouched_all"],
        )
        # Under --sort ready, genuinely weekly-ready untouched beats mixed (weekly decoupled, 5h ready)
        self.assertEqual(
            [a["alias"] for a in self.mod._sort_quota_accounts([mixed, longer, untouched], sort_mode="ready")],
            ["untouched_all", "mixed_dec", "longer_cd"],
        )

    # --- v0.3.2 bug fixes (BUG-01..BUG-14), hardenings (H1..H7), and cross-host offline stats ---

    def test_bug01_tier_upgrade_downgrade_and_hub_ping_pong_prevention(self) -> None:
        now_dt = dt.datetime.now(dt.timezone.utc)
        now_iso = now_dt.isoformat()
        older_iso = (now_dt - dt.timedelta(hours=2)).isoformat()
        newer_iso = (now_dt + dt.timedelta(minutes=5)).isoformat()

        # 1. Upgraded Free -> Pro with stale hub_tier="free" (and depleted Pro with disabled 3p-5h bucket!)
        depleted_pro_quota = {
            "alias": "upgraded",
            "email": "upgraded@example.com",
            "ok": True,
            "stale": False,
            "fetched_at": now_iso,
            "groups": [
                {
                    "name": "Gemini Models",
                    "buckets": [
                        {"id": "gemini-weekly", "window": "weekly", "pool": "gemini-shared", "remaining_fraction": 0.4, "disabled": False, "reset_time": (now_dt + dt.timedelta(days=2)).strftime("%Y-%m-%dT%H:%M:%SZ"), "description": "used"},
                        {"id": "gemini-5h", "window": "5h", "pool": "gemini-shared", "remaining_fraction": 0.0, "disabled": True, "reset_time": None, "description": ""},
                    ],
                },
                {
                    "name": "Claude and GPT models",
                    "buckets": [
                        {"id": "3p-weekly", "window": "weekly", "pool": "claude-gpt", "remaining_fraction": 0.6, "disabled": False, "reset_time": None, "description": ""},
                        {"id": "3p-5h", "window": "5h", "pool": "claude-gpt", "remaining_fraction": 0.0, "disabled": True, "reset_time": None, "description": ""},
                    ],
                },
            ],
        }
        self.assertEqual(self.mod._quota_structural_tier_signal(depleted_pro_quota), "paid")
        self.assertEqual(
            self.mod.infer_account_tier({"hub_tier": "free", "hub_tier_name": "Free"}, depleted_pro_quota),
            ("pro", "Pro", "inferred"),
        )
        # Manual override still wins over structural inference
        self.assertEqual(
            self.mod.infer_account_tier({"hub_tier": "free", "tier_override": "free"}, depleted_pro_quota),
            ("free", "Free", "manual"),
        )

        # 2. Downgraded Pro/Ultra -> Free when fresh non-stale quota is newer than hub_tier_updated_at
        free_quota_fresh = {
            "alias": "downgraded",
            "email": "downgraded@example.com",
            "ok": True,
            "stale": False,
            "fetched_at": now_iso,
            "groups": [{
                "name": "Gemini Models",
                "buckets": [{"id": "gemini-weekly", "window": "weekly", "pool": "gemini-shared", "remaining_fraction": 0.5, "disabled": False, "description": "used"}],
            }],
        }
        self.assertEqual(
            self.mod.infer_account_tier({"hub_tier": "pro", "hub_tier_updated_at": older_iso}, free_quota_fresh),
            ("free", "Free", "inferred"),
        )
        self.assertEqual(
            self.mod.infer_account_tier({"hub_tier": "ultra"}, free_quota_fresh),
            ("free", "Free", "inferred"),
        )
        # If hub_tier_updated_at is NEWER than quota.fetched_at, or quota is stale, keep hub_tier
        self.assertEqual(
            self.mod.infer_account_tier({"hub_tier": "pro", "hub_tier_updated_at": newer_iso}, free_quota_fresh),
            ("pro", "Pro", "hub"),
        )
        stale_free = dict(free_quota_fresh, stale=True, ok=False)
        self.assertEqual(
            self.mod.infer_account_tier({"hub_tier": "pro", "hub_tier_updated_at": older_iso}, stale_free),
            ("pro", "Pro", "hub"),
        )

        # 3. End-to-end list + quota --pro-first + ping-pong prevention + fresh fetch cleanup + meta --tier auto
        self._seed_quota_account("upgraded", "upgraded@example.com", "rt-upgraded")
        self._seed_quota_account("freeonly", "freeonly@example.com", "rt-freeonly")
        up_obj = {"auth_method": "consumer", "id_token_email": "upgraded@example.com", "token": {"refresh_token": "rt-upgraded"}}
        fr_obj = {"auth_method": "consumer", "id_token_email": "freeonly@example.com", "token": {"refresh_token": "rt-freeonly"}}
        self.mod.save_meta({
            "upgraded": {"email": "upgraded@example.com", "hub_tier": "free", "hub_tier_name": "Free"},
            "freeonly": {"email": "freeonly@example.com", "hub_tier": "free", "hub_tier_name": "Free"},
        })
        q_up = dict(depleted_pro_quota, rt_hash=self.mod.token_hash(up_obj))
        q_fr = {
            "alias": "freeonly",
            "email": "freeonly@example.com",
            "ok": True,
            "stale": False,
            "fetched_at": now_iso,
            "rt_hash": self.mod.token_hash(fr_obj),
            "groups": [{
                "name": "Gemini Models",
                "buckets": [{"id": "gemini-weekly", "window": "weekly", "pool": "gemini-shared", "remaining_fraction": 0.5, "disabled": False, "reset_time": (now_dt + dt.timedelta(hours=10)).strftime("%Y-%m-%dT%H:%M:%SZ"), "description": "used"}],
            }],
        }
        self.mod._save_quota_cache({"accounts": {"upgraded": q_up, "freeonly": q_fr}})

        # list --json immediately reports upgraded as Pro
        buf_list = io.StringIO()
        with mock.patch.object(self.mod, "read_active_credential", return_value=None), \
             mock.patch.object(sys, "argv", ["agy-acct", "list", "--json"]), \
             contextlib.redirect_stdout(buf_list):
            self.assertEqual(self.mod.main(), 0)
        by_alias = {item["alias"]: item for item in json.loads(buf_list.getvalue())}
        self.assertEqual(by_alias["upgraded"]["tier"], "pro")
        self.assertEqual(by_alias["upgraded"]["tier_label"], "Pro")
        self.assertEqual(by_alias["upgraded"]["tier_source"], "inferred")
        self.assertEqual(by_alias["freeonly"]["tier"], "free")

        # quota --sort cd --pro-first sorts upgraded (Pro) AHEAD of freeonly (earlier CD but Free)
        buf_q = io.StringIO()
        with mock.patch.object(self.mod, "read_active_credential", return_value=None), \
             mock.patch.object(self.mod, "probe_live_hub", return_value={"live_hub_email": None}), \
             mock.patch.object(sys, "argv", ["agy-acct", "quota", "--sort", "cd", "--pro-first", "--json"]), \
             contextlib.redirect_stdout(buf_q):
            self.assertEqual(self.mod.main(), 0)
        q_items = json.loads(buf_q.getvalue())["accounts"]
        self.assertEqual([a["alias"] for a in q_items], ["upgraded", "freeonly"])
        self.assertEqual(q_items[0]["tier"], "pro")

        # Ping-pong guard: un-restarted Live Hub reporting stale "free" MUST NOT write hub_tier back
        self.mod.save_meta({"upgraded": {"email": "upgraded@example.com"}})
        self.mod._sync_hub_tier_to_meta(
            {"live_hub_email": "upgraded@example.com", "live_hub_tier": "free", "live_hub_tier_name": "Free"}
        )
        self.assertNotIn("hub_tier", self.mod.load_meta().get("upgraded", {}))

        # Non-contradicting Live Hub ("pro") writes hub_tier AND hub_tier_updated_at
        self.mod._sync_hub_tier_to_meta(
            {"live_hub_email": "upgraded@example.com", "live_hub_tier": "pro", "live_hub_tier_name": "Google AI Pro"}
        )
        m_synced = self.mod.load_meta()["upgraded"]
        self.assertEqual(m_synced["hub_tier"], "pro")
        self.assertTrue(m_synced.get("hub_tier_updated_at"))

        # cmd_save also skips contradicting hub_tier ("free" vs fresh paid quota)
        self.mod.save_meta({"upgraded": {"email": "upgraded@example.com"}})
        with mock.patch.object(self.mod, "read_active_credential", return_value=up_obj), \
             mock.patch.object(self.mod, "write_active_credential"), \
             mock.patch.object(self.mod, "probe_live_hub", return_value={"live_hub_email": "upgraded@example.com", "live_hub_tier": "free", "live_hub_tier_name": "Free"}), \
             mock.patch.object(sys, "argv", ["agy-acct", "save", "upgraded", "--json"]), \
             contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(self.mod.main(), 0)
        self.assertNotIn("hub_tier", self.mod.load_meta().get("upgraded", {}))

        # Fresh ok cmd_quota --refresh clears stale contradicting hub_tier in .meta.json
        self.mod.save_meta({"upgraded": {"email": "upgraded@example.com", "hub_tier": "free", "hub_tier_name": "Free", "hub_tier_updated_at": older_iso}})
        fake_raw = {
            "ok": True,
            "source": "saved",
            "error": None,
            "needs_login": False,
            "token_rotated": False,
            "rt_hash": self.mod.token_hash(up_obj),
            "groups": depleted_pro_quota["groups"],
        }
        with mock.patch.object(self.mod, "read_active_credential", return_value=None), \
             mock.patch.object(self.mod, "probe_live_hub", return_value={"live_hub_email": None}), \
             mock.patch.object(self.mod, "_run_agy_usage_isolated", return_value=fake_raw), \
             mock.patch.object(sys, "argv", ["agy-acct", "quota", "upgraded", "--refresh", "--json"]), \
             contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(self.mod.main(), 0)
        m_after_refresh = self.mod.load_meta()["upgraded"]
        self.assertNotIn("hub_tier", m_after_refresh)
        self.assertNotIn("hub_tier_name", m_after_refresh)
        self.assertNotIn("hub_tier_updated_at", m_after_refresh)

        # cmd_meta --tier auto clears tier_override AND hub_tier / hub_tier_name / hub_tier_updated_at
        self.mod.save_meta({
            "upgraded": {
                "email": "upgraded@example.com",
                "tier_override": "ultra",
                "hub_tier": "free",
                "hub_tier_name": "Free",
                "hub_tier_updated_at": older_iso,
            }
        })
        with mock.patch.object(sys, "argv", ["agy-acct", "meta", "upgraded", "--tier", "auto", "--json"]), \
             contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(self.mod.main(), 0)
        m_auto = self.mod.load_meta()["upgraded"]
        for k in ("tier_override", "hub_tier", "hub_tier_name", "hub_tier_updated_at"):
            self.assertNotIn(k, m_auto)

    def test_bug03_bug04_bug07_bug14_quota_stale_orphan_rebind_and_merge(self) -> None:
        now_dt = dt.datetime.now(dt.timezone.utc)
        now_iso = now_dt.isoformat()

        # BUG-03: cached stale entry (including legacy ok=True, stale=True) must stay ok=False, stale=True without rewriting cache
        self._seed_quota_account("staleb3", "staleb3@example.com", "rt-staleb3")
        obj_b3 = {"auth_method": "consumer", "id_token_email": "staleb3@example.com", "token": {"refresh_token": "rt-staleb3"}}
        entry_b3 = self._make_quota_entry("staleb3", ok=True, stale=True, error="transient timeout", needs_login=True, fetched_at=now_iso)
        entry_b3["rt_hash"] = self.mod.token_hash(obj_b3)
        self.mod._save_quota_cache({"accounts": {"staleb3": entry_b3}})
        mtime_before = self.mod.quota_cache_path().stat().st_mtime_ns

        buf_b3 = io.StringIO()
        with mock.patch.object(self.mod, "read_active_credential", return_value=None), \
             mock.patch.object(self.mod, "probe_live_hub", return_value={"live_hub_email": None}), \
             mock.patch.object(sys, "argv", ["agy-acct", "quota", "staleb3", "--json"]), \
             contextlib.redirect_stdout(buf_b3):
            rc = self.mod.main()
        self.assertEqual(rc, 1)
        out_b3 = json.loads(buf_b3.getvalue())["accounts"][0]
        self.assertTrue(out_b3["from_cache"])
        self.assertTrue(out_b3["stale"])
        self.assertFalse(out_b3["ok"])
        self.assertEqual(out_b3["error"], "transient timeout")
        self.assertTrue(out_b3["needs_login"])
        self.assertEqual(self.mod.quota_cache_path().stat().st_mtime_ns, mtime_before)

        # BUG-04: rm cleans quota.json; full cmd_quota prunes orphans; mismatched email/rt_hash never leaks old groups/tier
        self._seed_quota_account("keepme", "keepme@example.com", "rt-keepme")
        keep_obj = {"auth_method": "consumer", "id_token_email": "keepme@example.com", "token": {"refresh_token": "rt-keepme"}}
        keep_q = self._make_quota_entry("keepme", fetched_at=now_iso)
        keep_q["rt_hash"] = self.mod.token_hash(keep_obj)
        orphan_q = self._make_quota_entry("ghost_alias", fetched_at=now_iso)
        reused_wrong_q = self._make_quota_entry("reused_slot", fetched_at=now_iso)
        reused_wrong_q["email"] = "old_owner@example.com"
        reused_wrong_q["rt_hash"] = "deadbeef00"
        self._seed_quota_account("reused_slot", "new_owner@example.com", "rt-new-owner")
        self.mod._save_quota_cache({"accounts": {
            "staleb3": entry_b3,
            "keepme": keep_q,
            "ghost_alias": orphan_q,
            "reused_slot": reused_wrong_q,
        }})

        # list --json must NOT inherit old_owner's Pro tier on reused_slot
        buf_l = io.StringIO()
        with mock.patch.object(self.mod, "read_active_credential", return_value=None), \
             mock.patch.object(sys, "argv", ["agy-acct", "list", "--json"]), \
             contextlib.redirect_stdout(buf_l):
            self.assertEqual(self.mod.main(), 0)
        reused_item = [x for x in json.loads(buf_l.getvalue()) if x["alias"] == "reused_slot"][0]
        self.assertEqual(reused_item["tier"], "unknown")

        # rm deletes quota.json entry
        with mock.patch.object(self.mod, "read_active_credential", return_value=None), \
             mock.patch.object(sys, "argv", ["agy-acct", "rm", "staleb3"]), \
             contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(self.mod.main(), 0)
        self.assertNotIn("staleb3", self.mod._load_quota_cache()["accounts"])

        # Full quota run prunes ghost_alias and does NOT reuse old_owner's stale groups on fetch failure for reused_slot
        fail_raw = {"ok": False, "source": "saved", "error": "net down", "needs_login": False, "token_rotated": False, "rt_hash": "new", "groups": []}
        with mock.patch.object(self.mod, "read_active_credential", return_value=None), \
             mock.patch.object(self.mod, "probe_live_hub", return_value={"live_hub_email": None}), \
             mock.patch.object(self.mod, "_run_agy_usage_isolated", return_value=fail_raw), \
             mock.patch.object(sys, "argv", ["agy-acct", "quota", "--json"]), \
             contextlib.redirect_stdout(buf_full := io.StringIO()):
            self.assertEqual(self.mod.main(), 1)
        reused_out = [x for x in json.loads(buf_full.getvalue())["accounts"] if x["alias"] == "reused_slot"][0]
        self.assertFalse(reused_out["stale"])
        self.assertEqual(reused_out["groups"], [])
        self.assertNotIn("ghost_alias", self.mod._load_quota_cache()["accounts"])

        # BUG-07: overwriting alias with different email via cmd_save & REMOTE_SYNC_PY clears old metadata & quota cache
        self.mod.save_meta({
            "keepme": {
                "email": "keepme@example.com",
                "hub_tier": "pro",
                "hub_tier_name": "Pro",
                "hub_tier_updated_at": now_iso,
                "tier_override": "ultra",
                "note": "old note",
                "disabled": True,
            }
        })
        new_cred = {"auth_method": "consumer", "id_token_email": "different@example.com", "token": {"refresh_token": "rt-diff"}}
        with mock.patch.object(self.mod, "read_active_credential", return_value=new_cred), \
             mock.patch.object(self.mod, "write_active_credential"), \
             mock.patch.object(self.mod, "probe_live_hub", return_value={"live_hub_email": None}), \
             mock.patch.object(sys, "argv", ["agy-acct", "save", "keepme", "--json"]), \
             contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(self.mod.main(), 0)
        m_rebound = self.mod.load_meta()["keepme"]
        self.assertEqual(m_rebound["email"], "different@example.com")
        for k in ("hub_tier", "hub_tier_name", "hub_tier_updated_at", "tier_override", "note", "disabled"):
            self.assertNotIn(k, m_rebound)
        self.assertNotIn("keepme", self.mod._load_quota_cache()["accounts"])

        # Also verify REMOTE_SYNC_PY clears old metadata & quota cache when alias email changes
        self.mod.save_meta({
            "syncslot": {
                "email": "first@example.com",
                "hub_tier": "pro",
                "tier_override": "pro",
                "note": "old sync note",
                "disabled": True,
                "updated_at": "2026-01-01T00:00:00Z",
            }
        })
        self.mod.write_secret_json(
            self.mod.ACCOUNTS_DIR / "syncslot.json",
            {"auth_method": "consumer", "id_token_email": "first@example.com", "token": {"refresh_token": "rt-first"}},
        )
        self.mod._save_quota_cache({"accounts": {"syncslot": self._make_quota_entry("syncslot", fetched_at=now_iso)}})
        sync_payload = {
            "force": True,
            "items": [{
                "alias": "syncslot",
                "token": {"auth_method": "consumer", "id_token_email": "second@example.com", "token": {"refresh_token": "rt-second"}},
                "meta": {"updated_at": now_iso},
            }],
        }
        proc_sync = subprocess.run(
            [sys.executable, "-c", self.mod.REMOTE_SYNC_PY],
            input=json.dumps(sync_payload),
            text=True,
            capture_output=True,
            env=os.environ.copy(),
        )
        self.assertEqual(proc_sync.returncode, 0, proc_sync.stderr)
        m_sync = self.mod.load_meta()["syncslot"]
        self.assertEqual(m_sync["email"], "second@example.com")
        for k in ("hub_tier", "tier_override", "note", "disabled"):
            self.assertNotIn(k, m_sync)
        self.assertNotIn("syncslot", self.mod._load_quota_cache()["accounts"])

        # BUG-14: concurrent writer adding acct_b while slow cmd_quota acct_a runs MUST NOT be lost
        self._seed_quota_account("acct_a", "a@example.com", "rt-a")
        self._seed_quota_account("acct_b", "b@example.com", "rt-b")
        obj_a = {"auth_method": "consumer", "id_token_email": "a@example.com", "token": {"refresh_token": "rt-a"}}
        obj_b = {"auth_method": "consumer", "id_token_email": "b@example.com", "token": {"refresh_token": "rt-b"}}
        self.mod._save_quota_cache({"accounts": {}})

        def fake_fetch_a(alias, obj, timeout, fetched_at=None):
            # Simulate concurrent process writing acct_b into quota.json mid-fetch
            b_entry = self._make_quota_entry("acct_b", fetched_at=now_iso)
            b_entry["rt_hash"] = self.mod.token_hash(obj_b)
            self.mod._save_quota_cache({"accounts": {"acct_b": b_entry}})
            return {
                "ok": True,
                "source": "saved",
                "error": None,
                "needs_login": False,
                "token_rotated": False,
                "rt_hash": self.mod.token_hash(obj_a),
                "groups": self._make_quota_entry("acct_a", fetched_at=now_iso)["groups"],
            }

        with mock.patch.object(self.mod, "read_active_credential", return_value=None), \
             mock.patch.object(self.mod, "probe_live_hub", return_value={"live_hub_email": None}), \
             mock.patch.object(self.mod, "_run_agy_usage_isolated", side_effect=fake_fetch_a), \
             mock.patch.object(sys, "argv", ["agy-acct", "quota", "acct_a", "--refresh", "--json"]), \
             contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(self.mod.main(), 0)
        merged_cache = self.mod._load_quota_cache()["accounts"]
        self.assertIn("acct_a", merged_cache)
        self.assertIn("acct_b", merged_cache)

    def test_bug06_bug09_bug10_bug11_and_hardenings(self) -> None:
        # BUG-06: transient _scan_conversation_db error on valid SQLite DB does NOT poison cache
        conv_dir = self.mod.CONVERSATIONS_DIR
        conv_dir.mkdir(parents=True, exist_ok=True)
        now_ts = int(dt.datetime.now(dt.timezone.utc).timestamp())
        db_ok = conv_dir / "transient.db"
        conn = sqlite3.connect(str(db_ok))
        conn.execute("CREATE TABLE gen_metadata (idx INTEGER PRIMARY KEY, data BLOB)")
        conn.execute("INSERT INTO gen_metadata VALUES (0, ?)", (self._make_pb_gen_metadata(step_uuid="aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa", model="gemini-4-neon", inp=100, out=20, cache_read=80, ttft_ms=500.0, stream_ms=200.0),))
        conn.commit()
        conn.close()
        os.utime(db_ok, (now_ts, now_ts))

        with mock.patch.object(self.mod, "_scan_conversation_db", side_effect=sqlite3.OperationalError("database is locked")):
            r_err = self.mod.collect_local_stats(days="7")
        self.assertEqual(r_err["generations_count"], 0)
        self.assertNotIn("transient.db", self.mod._load_stats_cache().get("files", {}))
        r_retry = self.mod.collect_local_stats(days="7")
        self.assertEqual(r_retry["generations_count"], 1)

        # BUG-09: tier normalization precedence ultra -> pro -> free + multi-Hub primary binding
        self.assertEqual(self.mod._normalize_hub_tier("free-pro-promo", None, None), "pro")
        self.assertEqual(self.mod._normalize_hub_tier("g1-ultra-pro", None, None), "ultra")
        self.assertEqual(self.mod._normalize_hub_tier("standard-free", None, None), "free")

        daemon_dir = self.mod.APP2_DAEMON_DIR
        daemon_dir.mkdir(parents=True, exist_ok=True)
        hub_a = daemon_dir / "hub_a.json"
        hub_b = daemon_dir / "hub_b.json"
        hub_b.write_text(json.dumps({"pid": 2002, "httpPort": 19002, "csrfToken": "tok-b"}), encoding="utf-8")
        os.chmod(hub_b, 0o600)
        hub_a.write_text(json.dumps({"pid": 2001, "httpPort": 19001, "csrfToken": "tok-a"}), encoding="utf-8")
        os.chmod(hub_a, 0o600)
        os.utime(hub_b, (now_ts - 10, now_ts - 10))
        os.utime(hub_a, (now_ts, now_ts))  # Hub A is newest (primary)

        def fake_rpc(port, csrf, method, timeout=1.5):
            if method == "GetAllCascadeTrajectories":
                return {"trajectorySummaries": {}}
            if port == 19001:
                # Hub A has email only (no tier)
                return {"userStatus": {"email": "hub-a@example.com"}}
            # Hub B has different email + Ultra tier (must NOT cross-pollute Hub A!)
            return {"userStatus": {"email": "hub-b@example.com", "userTier": {"id": "g1-ultra-tier", "name": "Ultra"}}}

        with mock.patch.object(self.mod, "_validate_hub_process", return_value=True), \
             mock.patch.object(self.mod, "_hub_connect_rpc", side_effect=fake_rpc):
            info = self.mod.probe_live_hub()
        self.assertEqual(info["live_hub_email"], "hub-a@example.com")
        self.assertIsNone(info["live_hub_tier"])
        self.assertIsNone(info["live_hub_tier_name"])

        # BUG-10: cmd_config_import normalizes using imported host_aliases, NOT pre-existing local host_aliases
        self.mod.save_config({
            "self_host": "local",
            "hosts": ["local", "old_target"],
            "ssh_targets": {},
            "host_aliases": {"devbox": "old_target"},
            "launchd_label": "io.github.agy-acct.keychain",
        })
        imp_path = self.tmp_path / "import_cfg.json"
        imp_path.write_text(json.dumps({
            "schema_version": 1,
            "config": {
                "self_host": "macbook",
                "hosts": ["macbook", "devbox", "db"],
                "ssh_targets": {"db": "devbox-ssh"},
                "host_aliases": {"db": "devbox"},
            },
        }), encoding="utf-8")
        with mock.patch.object(sys, "argv", ["agy-acct", "config-import", str(imp_path), "--json"]), \
             contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(self.mod.main(), 0)
        cfg_after = self.mod.load_config()
        self.assertEqual(cfg_after["hosts"], ["macbook", "devbox"])
        self.assertEqual(cfg_after["ssh_targets"], {"devbox": "devbox-ssh"})
        self.assertEqual(cfg_after["host_aliases"], {"db": "devbox"})

        # BUG-11: deploy_script_to_host preserves valid remote self_host in hosts and ensures invariant when missing
        captured_scripts: list[tuple[str, dict]] = []

        def fake_remote_exec(host, script, payload, timeout=25):
            captured_scripts.append((script, payload))
            # Force Linux inside isolated subprocess so macOS launchctl / Aqua LaunchAgent is NEVER invoked in tests
            safe_script = "import platform as _p\n_p.system = lambda: 'Linux'\n" + script
            proc = subprocess.run(
                [sys.executable, "-c", safe_script],
                input=json.dumps(payload),
                text=True,
                capture_output=True,
                env=os.environ.copy(),
            )
            if proc.returncode != 0:
                raise RuntimeError(proc.stderr)
            return proc.stdout.strip()

        # Case A: remote config already has self_host="devbox" in hosts=["devbox", "node2"] -> deploying via backup alias keeps "devbox"
        self.mod.save_config({"self_host": "devbox", "hosts": ["devbox", "node2"], "ssh_targets": {}, "host_aliases": {}})
        with mock.patch.object(self.mod, "_remote_py_exec", side_effect=fake_remote_exec):
            res_a = self.mod.deploy_script_to_host("devbox_backup")
        self.assertIn("script updated", res_a)
        cfg_a = self.mod.load_config()
        self.assertEqual(cfg_a["self_host"], "devbox")
        self.assertIn(cfg_a["self_host"], cfg_a["hosts"])

        # Case B: remote config had self_host="orphan" NOT in hosts=["node2"] -> sets self_host="devbox_new" and inserts into hosts
        self.mod.save_config({"self_host": "orphan", "hosts": ["node2"], "ssh_targets": {}, "host_aliases": {}})
        with mock.patch.object(self.mod, "_remote_py_exec", side_effect=fake_remote_exec):
            self.mod.deploy_script_to_host("devbox_new")
        cfg_b = self.mod.load_config()
        self.assertEqual(cfg_b["self_host"], "devbox_new")
        self.assertIn("devbox_new", cfg_b["hosts"])
        self.assertIn("node2", cfg_b["hosts"])

        # H1: cmd_all_status runs remote checks in parallel while preserving original host order
        self.mod.save_config({"self_host": "local", "hosts": ["local", "h1", "h2", "h3"], "ssh_targets": {}, "host_aliases": {}})
        delays = {"h1": 0.18, "h2": 0.02, "h3": 0.10}

        def fake_ssh_status(host, cmd, stdin_text=None, timeout=25):
            time.sleep(delays[host])
            payload = json.dumps({
                "active_email": f"{host}@example.com",
                "rt_hash": f"hash-{host}",
                "app2_runtime": "ok",
                "warnings": [],
                "notes": [],
            })
            return subprocess.CompletedProcess(["ssh"], 0, stdout=payload, stderr="")

        t0 = time.monotonic()
        buf_all = io.StringIO()
        with mock.patch.object(self.mod, "collect_status_data", return_value={"active_email": "local@example.com", "rt_hash": "hash-local", "app2_runtime": "ok", "warnings": [], "notes": []}), \
             mock.patch.object(self.mod, "ssh_run", side_effect=fake_ssh_status), \
             mock.patch.object(sys, "argv", ["agy-acct", "all-status", "--json"]), \
             contextlib.redirect_stdout(buf_all):
            self.assertEqual(self.mod.main(), 0)
        elapsed = time.monotonic() - t0
        rows = json.loads(buf_all.getvalue())
        self.assertEqual([r["host"] for r in rows], ["local", "h1", "h2", "h3"])
        self.assertLess(elapsed, 0.28)  # sequential would be >= 0.30s

        # H3: _quit_macos_app_bundle returns quit-timeout on osascript TimeoutExpired
        with mock.patch.object(self.mod.subprocess, "run", side_effect=subprocess.TimeoutExpired(["osascript"], 8.0)):
            self.assertEqual(self.mod._quit_macos_app_bundle("Antigravity", lambda: [123], timeout=8.0), "quit-timeout")

        # H4: _persist_rotated_token retries on LockContentionError and succeeds
        self._seed_quota_account("rot_retry", "rot_retry@example.com", "rt-before")
        orig_rot = {"auth_method": "consumer", "id_token_email": "rot_retry@example.com", "token": {"refresh_token": "rt-before"}}
        upd_rot = {"auth_method": "consumer", "id_token_email": "rot_retry@example.com", "token": {"refresh_token": "rt-after"}}
        attempts = {"n": 0}
        real_lock = self.mod.acquire_switch_lock

        @contextlib.contextmanager
        def flaky_lock():
            attempts["n"] += 1
            if attempts["n"] < 3:
                raise self.mod.LockContentionError("busy")
            with real_lock():
                yield

        with mock.patch.object(self.mod, "acquire_switch_lock", side_effect=flaky_lock):
            rotated, new_hash = self.mod._persist_rotated_token("rot_retry", orig_rot, upd_rot)
        self.assertTrue(rotated)
        self.assertEqual(attempts["n"], 3)
        self.assertEqual(new_hash, self.mod.token_hash(upd_rot))

        # H5: _kc_via_aqua refuses symlink KC_LOCK_FILE
        self.mod.ensure_accounts_dir()
        if self.mod.KC_LOCK_FILE.exists() or self.mod.KC_LOCK_FILE.is_symlink():
            self.mod.KC_LOCK_FILE.unlink()
        dummy_target = self.tmp_path / "symlink_target"
        dummy_target.write_text("x", encoding="utf-8")
        self.mod.KC_LOCK_FILE.symlink_to(dummy_target)
        with self.assertRaisesRegex(RuntimeError, "Refusing symlink lock file"):
            self.mod._kc_via_aqua({"op": "read"})
        self.mod.KC_LOCK_FILE.unlink()

        # H7: _run_agy_usage_isolated forwards whitelisted proxy vars and excludes arbitrary secrets
        captured_env: dict[str, str] = {}

        def fake_exec_usage(cwd, env, timeout, fetched_at=None):
            captured_env.update(env)
            return [], None, False

        with mock.patch.dict(os.environ, {"HTTPS_PROXY": "http://proxy.example.com:8080", "no_proxy": "localhost", "UNRELATED_SECRET": "nope"}), \
             mock.patch.object(self.mod, "_execute_agy_usage", side_effect=fake_exec_usage):
            self.mod._run_agy_usage_isolated("rot_retry", orig_rot, timeout=10)
        self.assertEqual(captured_env.get("HTTPS_PROXY"), "http://proxy.example.com:8080")
        self.assertEqual(captured_env.get("no_proxy"), "localhost")
        self.assertNotIn("UNRELATED_SECRET", captured_env)

    def test_stats_dual_dir_and_all_hosts_dedup_failover_hist_and_needs_sync(self) -> None:
        now_dt = dt.datetime.now(dt.timezone.utc)
        now_ts = int(now_dt.timestamp())

        def write_conv_db(path: Path, rows: list[tuple[str, int, int, int, float, float]]) -> None:
            path.parent.mkdir(parents=True, exist_ok=True)
            conn = sqlite3.connect(str(path))
            conn.execute("CREATE TABLE gen_metadata (idx INTEGER PRIMARY KEY, data BLOB)")
            for idx, (model, inp, out, cache_r, ttft, stream) in enumerate(rows):
                conn.execute(
                    "INSERT INTO gen_metadata VALUES (?, ?)",
                    (idx, self._make_pb_gen_metadata(step_uuid=f"00000000-0000-0000-0000-{idx:012d}", model=model, inp=inp, out=out, cache_read=cache_r, ttft_ms=ttft, stream_ms=stream)),
                )
            conn.commit()
            conn.close()
            os.utime(path, (now_ts, now_ts))

        # 1. Local dual-dir scan (antigravity + antigravity-cli), deduped by filename, excluding antigravity-ide
        write_conv_db(self.mod.CONVERSATIONS_DIR / "shared.db", [("gemini-4-neon", 100, 50, 400, 1000.0, 500.0)])
        write_conv_db(self.mod.CLI_CONVERSATIONS_DIR / "shared.db", [("gemini-4-neon", 100, 50, 400, 1000.0, 500.0)])
        write_conv_db(self.mod.CLI_CONVERSATIONS_DIR / "cli_only.db", [("gemini-4-neon", 200, 100, 600, 1400.0, 1000.0)])
        ide_dir = self.tmp_path / ".gemini" / "antigravity-ide" / "conversations"
        write_conv_db(ide_dir / "ide_ignored.db", [("gemini-4-neon", 99999, 99999, 99999, 500.0, 500.0)])

        local_rep = self.mod.collect_local_stats(days="7", now=now_dt, include_hist=True)
        self.assertEqual(local_rep["scope"], "local")
        self.assertEqual(len(local_rep["machine_id"]), 12)
        self.assertEqual(local_rep["conversations_scanned"], 2)  # shared.db deduped + cli_only.db; ide_ignored.db excluded
        self.assertEqual(local_rep["generations_count"], 2)
        self.assertEqual(local_rep["total_input_tokens"], 300)
        self.assertNotIn("ttft_log_hist", local_rep)
        self.assertNotIn("tps_log_hist", local_rep)
        self.assertIn("ttft_log_hist", local_rep["models"][0])
        self.assertIn("tps_log_hist", local_rep["models"][0])

        # Explicit conversations_dir scans ONLY that directory
        only_main = self.mod.collect_local_stats(days="7", conversations_dir=self.mod.CONVERSATIONS_DIR, now=now_dt)
        self.assertEqual(only_main["conversations_scanned"], 1)

        # 2. Cross-host aggregation: machine_id dedup, alias skip, automatic failover, cached fallback, needs_script_sync, offline, and 2% log-hist medians
        self.mod.save_config({
            "self_host": "local",
            "hosts": ["local", "node_a", "node_a_alt", "node_legacy", "node_down"],
            "ssh_targets": {},
            "host_aliases": {},
        })

        def make_remote_report(mid: str, ttft_vals: list[float], tps_vals: list[float], inp: int, out: int, cache_r: int) -> dict:
            th: dict[str, int] = {}
            sh: dict[str, int] = {}
            for v in ttft_vals:
                self.mod._log_hist_add(th, v)
            for v in tps_vals:
                self.mod._log_hist_add(sh, v)
            return {
                "version": self.mod.__version__,
                "scope": "local",
                "machine_id": mid,
                "days": "7",
                "generated_at": now_dt.isoformat(),
                "conversations_scanned": 3,
                "generations_count": len(ttft_vals),
                "total_input_tokens": inp,
                "total_output_tokens": out,
                "total_cache_read_tokens": cache_r,
                "cache_hit_rate": round(cache_r / (inp + cache_r), 4),
                "median_ttft_ms": round(sorted(ttft_vals)[len(ttft_vals) // 2], 1),
                "median_tok_per_sec": round(sorted(tps_vals)[len(tps_vals) // 2], 1),
                "models": [{
                    "model": "gemini-4-neon",
                    "generations": len(ttft_vals),
                    "input_tokens": inp,
                    "output_tokens": out,
                    "cache_read_tokens": cache_r,
                    "median_ttft_ms": round(sorted(ttft_vals)[len(ttft_vals) // 2], 1),
                    "median_tok_per_sec": round(sorted(tps_vals)[len(tps_vals) // 2], 1),
                    "ttft_log_hist": th,
                    "tps_log_hist": sh,
                }],
            }

        remote_a_rep = make_remote_report("aaaa1111bbbb", [2000.0, 2200.0, 2400.0], [120.0, 140.0, 160.0], 500, 200, 1500)
        called_hosts: list[str] = []

        # Run 1: node_a and node_a_alt return SAME machine_id -> deduped cleanly (zero double-counting!)
        def ssh_run_1(host, cmd, stdin_text=None, timeout=15):
            called_hosts.append(host)
            if host in ("node_a", "node_a_alt"):
                return subprocess.CompletedProcess(["ssh"], 0, stdout=json.dumps(remote_a_rep), stderr="")
            if host == "node_legacy":
                return subprocess.CompletedProcess(["ssh"], 2, stdout="", stderr="agy-acct: error: argument cmd: invalid choice: 'stats'")
            return subprocess.CompletedProcess(["ssh"], 255, stdout="", stderr="ssh: connect to host node_down: Operation timed out")

        with mock.patch.object(self.mod, "local_machine_id", return_value="local0000001"), \
             mock.patch.object(self.mod, "_resolve_ssh_endpoint", return_value=None), \
             mock.patch.object(self.mod, "ssh_run", side_effect=ssh_run_1), \
             mock.patch.object(sys, "argv", ["agy-acct", "stats", "--all-hosts", "--days", "7", "--json"]), \
             contextlib.redirect_stdout(buf1 := io.StringIO()):
            self.assertEqual(self.mod.main(), 0)
        r1 = json.loads(buf1.getvalue())
        self.assertEqual(r1["scope"], "all-hosts")
        # local (2 gens, 300 inp) + node_a (3 gens, 500 inp); node_a_alt MUST NOT double-count!
        self.assertEqual(r1["generations_count"], 5)
        self.assertEqual(r1["total_input_tokens"], 800)
        hosts_map1 = {h["host"]: h for h in r1["hosts"]}
        self.assertEqual(list(hosts_map1.keys()), ["local", "node_a", "node_legacy", "node_down"])
        self.assertEqual(hosts_map1["node_a"]["status"], "ok")
        self.assertEqual(hosts_map1["node_a"]["deduped_aliases"], ["node_a_alt"])
        self.assertEqual(hosts_map1["node_legacy"]["status"], "needs_script_sync")
        self.assertEqual(hosts_map1["node_down"]["status"], "offline")
        # Combined TTFTs: [1000, 1400, 2000, 2200, 2400] -> exact median = 2000.0 (2% log bin within 2%)
        self.assertAlmostEqual(r1["median_ttft_ms"], 2000.0, delta=45.0)
        self.assertTrue(self.mod.remote_stats_cache_path().exists())
        self.assertEqual(stat.S_IMODE(self.mod.remote_stats_cache_path().stat().st_mode), 0o600)

        # Run 2: cached machine_id groups [node_a, node_a_alt] -> node_a_alt is SKIPPED when node_a succeeds!
        called_hosts.clear()
        with mock.patch.object(self.mod, "local_machine_id", return_value="local0000001"), \
             mock.patch.object(self.mod, "_resolve_ssh_endpoint", return_value=None), \
             mock.patch.object(self.mod, "ssh_run", side_effect=ssh_run_1):
            r2 = self.mod.collect_all_hosts_stats(days="7", now=now_dt)
        self.assertIn("node_a", called_hosts)
        self.assertNotIn("node_a_alt", called_hosts)
        self.assertEqual(r2["generations_count"], 5)

        # Run 3: node_a fails -> automatic FAILOVER to node_a_alt succeeds!
        called_hosts.clear()

        def ssh_run_failover(host, cmd, stdin_text=None, timeout=15):
            called_hosts.append(host)
            if host == "node_a":
                return subprocess.CompletedProcess(["ssh"], 255, stdout="", stderr="ssh: connect failed")
            if host == "node_a_alt":
                return subprocess.CompletedProcess(["ssh"], 0, stdout=json.dumps(remote_a_rep), stderr="")
            if host == "node_legacy":
                return subprocess.CompletedProcess(["ssh"], 2, stdout="", stderr="invalid choice: 'stats'")
            return subprocess.CompletedProcess(["ssh"], 255, stdout="", stderr="timeout")

        with mock.patch.object(self.mod, "local_machine_id", return_value="local0000001"), \
             mock.patch.object(self.mod, "_resolve_ssh_endpoint", return_value=None), \
             mock.patch.object(self.mod, "ssh_run", side_effect=ssh_run_failover):
            r3 = self.mod.collect_all_hosts_stats(days="7", now=now_dt)
        self.assertEqual(called_hosts.count("node_a"), 1)
        self.assertEqual(called_hosts.count("node_a_alt"), 1)
        hosts_map3 = {h["host"]: h for h in r3["hosts"]}
        self.assertEqual(hosts_map3["node_a_alt"]["status"], "ok")
        self.assertEqual(hosts_map3["node_a_alt"]["deduped_aliases"], ["node_a"])
        self.assertEqual(r3["generations_count"], 5)

        # Run 4: BOTH node_a and node_a_alt fail -> graceful degradation to status="cached"
        def ssh_run_all_down(host, cmd, stdin_text=None, timeout=15):
            return subprocess.CompletedProcess(["ssh"], 255, stdout="", stderr="network unreachable")

        with mock.patch.object(self.mod, "local_machine_id", return_value="local0000001"), \
             mock.patch.object(self.mod, "_resolve_ssh_endpoint", return_value=None), \
             mock.patch.object(self.mod, "ssh_run", side_effect=ssh_run_all_down):
            r4 = self.mod.collect_all_hosts_stats(days="7", now=now_dt)
        hosts_map4 = {h["host"]: h for h in r4["hosts"]}
        self.assertEqual(hosts_map4["node_a"]["status"], "cached")
        self.assertEqual(r4["generations_count"], 5)

    def test_status_cli_version_and_linux_hub_visibility(self) -> None:
        tok = {"id_token_email": "active@example.com", "token": {"refresh_token": "rt-active"}}
        fake_hub = {
            "hub_pids": [4321],
            "live_hub_email": "stale-hub@example.com",
            "live_hub_tier": "pro",
            "live_hub_tier_name": "Google AI Pro",
            "active_trajectories": 0,
            "client_busy": False,
            "rpc_unreachable": False,
            "live_hub_count": 1,
        }
        with mock.patch.object(self.mod, "is_macos", return_value=False), \
             mock.patch.object(self.mod, "find_linux_ssh_ls", return_value=[]), \
             mock.patch.object(self.mod, "probe_live_hub", return_value=fake_hub):
            self.mod.write_secret_json(self.mod.ACTIVE_TOKEN_FILE, tok)
            self.mod.write_secret_json(self.mod.APP2_TOKEN_FILE, tok)
            buf = io.StringIO()
            with contextlib.redirect_stdout(buf):
                rc = self.mod.cmd_status(type("A", (), {"json": True})())
            self.assertEqual(rc, 0)
            data = json.loads(buf.getvalue())
            self.assertEqual(data["cli_version"], self.mod.__version__)
            self.assertEqual(data["hub_pids"], [4321])
            self.assertIn("hub_pids=[4321]", data["app2_runtime"])
            self.assertTrue(any("stale-hub@example.com" in n for n in data["notes"]))

            txt_buf = io.StringIO()
            with contextlib.redirect_stdout(txt_buf):
                self.mod._print_status_block(data)
            self.assertIn(f"cli=v{self.mod.__version__}", txt_buf.getvalue())

    def test_sync_and_switch_dedup_failover_and_parallel(self) -> None:
        self._seed_accounts()
        cfg = {
            "self_host": "local",
            "hosts": ["local", "box_lan", "box_vpn", "node_b"],
            "ssh_targets": {},
            "host_aliases": {},
            "launchd_label": self.mod.DEFAULT_LAUNCHD_LABEL,
        }
        self.mod.save_config(cfg)
        self.mod._save_remote_stats_cache({
            "version": 1,
            "host_machine_ids": {"box_lan": "mid-box", "box_vpn": "mid-box", "node_b": "mid-b"},
            "reports": {},
        })

        # 1. cmd_sync --script-only: no `ssh true` pre-probe, deduplicates box_lan/box_vpn, fails over on box_lan error
        deploy_calls: list[str] = []

        def fake_deploy(host: str) -> str:
            deploy_calls.append(host)
            if host == "box_lan":
                raise RuntimeError("LAN unreachable")
            return f"ok-{host}"

        ssh_probe_calls: list[str] = []

        def unexpected_ssh_run(host: str, cmd: str, stdin_text=None, timeout=25):
            ssh_probe_calls.append(f"{host}:{cmd}")
            return subprocess.CompletedProcess(["ssh"], 0, "", "")

        with mock.patch.object(self.mod, "_resolve_ssh_endpoint", return_value=None), \
             mock.patch.object(self.mod, "deploy_script_to_host", side_effect=fake_deploy), \
             mock.patch.object(self.mod, "ssh_run", side_effect=unexpected_ssh_run), \
             contextlib.redirect_stdout(out_buf := io.StringIO()):
            rc = self.mod.cmd_sync(type("A", (), {"hosts": None, "force": False, "with_script": False, "script_only": True})())
        self.assertEqual(rc, 0)
        self.assertEqual(ssh_probe_calls, [])
        self.assertIn("box_lan", deploy_calls)
        self.assertIn("box_vpn", deploy_calls)
        self.assertIn("node_b", deploy_calls)
        self.assertIn("Deduplicated alias(es)", out_buf.getvalue())

        # 2. _switch_targets: uniform remote account deduplicates box_lan/box_vpn and preserves target order
        acct_work = self.mod.resolve_account("work")
        sync_calls: list[str] = []
        use_calls: list[str] = []

        def fake_sync_acct(host: str, alias: str, obj, meta_entry, force: bool = False) -> str:
            sync_calls.append(host)
            if host == "box_lan":
                raise RuntimeError("LAN down")
            return "synced"

        def fake_use_ssh(host: str, cmd: str, stdin_text=None, timeout=35):
            use_calls.append(host)
            return subprocess.CompletedProcess(["ssh"], 0, stdout=f"switched {host}\n", stderr="")

        targets = [("box_lan", acct_work), ("box_vpn", acct_work), ("node_b", acct_work)]
        with mock.patch.object(self.mod, "_resolve_ssh_endpoint", return_value=None), \
             mock.patch.object(self.mod, "sync_account_to_host", side_effect=fake_sync_acct), \
             mock.patch.object(self.mod, "ssh_run", side_effect=fake_use_ssh), \
             contextlib.redirect_stdout(sw_buf := io.StringIO()):
            rc_sw = self.mod._switch_targets(targets, as_json=True)
        self.assertEqual(rc_sw, 0)
        sw_rows = json.loads(sw_buf.getvalue())
        self.assertEqual([r["host"] for r in sw_rows], ["box_lan", "box_vpn", "node_b"])
        self.assertTrue(all(r["ok"] for r in sw_rows))
        self.assertIn("same host as box_vpn", sw_rows[0]["detail"])
        self.assertEqual(sorted(use_calls), ["box_vpn", "node_b"])

    def test_log_hist_overflow_guard_offline_to_cached_and_compact_json(self) -> None:
        # HRD-05: extreme bin_idx values never raise OverflowError
        self.assertIsNone(self.mod._median_from_log_hist({"999999": 5, "-999999": 5}))
        mixed = {"999999": 100, "100": 1}
        med = self.mod._median_from_log_hist(mixed)
        self.assertIsNotNone(med)
        self.assertAlmostEqual(med, round(1.02 ** 100, 1), delta=0.2)

        merged: dict[str, int] = {}
        self.mod._merge_log_hists(merged, {"999999": 3, "-20000": 2, "50": 4})
        self.assertEqual(merged, {"50": 4})

        # HRD-06: stats.json and remote_stats.json use compact single-line JSON
        self.mod._save_stats_cache({"version": 1, "files": {"a.db": {"size": 10}}})
        raw_stats = self.mod.stats_cache_path().read_text(encoding="utf-8")
        self.assertEqual(len(raw_stats.splitlines()), 1)
        self.assertNotIn("\n  ", raw_stats)

        self.mod._save_remote_stats_cache({"version": 1, "host_machine_ids": {"h1": "m1"}, "reports": {}})
        raw_remote = self.mod.remote_stats_cache_path().read_text(encoding="utf-8")
        self.assertEqual(len(raw_remote.splitlines()), 1)
        self.assertNotIn("\n  ", raw_remote)

        # HRD-05: offline -> cached upgrade when two groups resolve the same machine_id
        cfg = {
            "self_host": "local",
            "hosts": ["local", "alias_a", "alias_b"],
            "ssh_targets": {},
            "host_aliases": {},
            "launchd_label": self.mod.DEFAULT_LAUNCHD_LABEL,
        }
        self.mod.save_config(cfg)
        cached_report = {
            "version": self.mod.__version__,
            "scope": "local",
            "machine_id": "same-mid-123",
            "days": "7",
            "generated_at": "2026-12-31T00:00:00+00:00",
            "conversations_scanned": 1,
            "generations_count": 2,
            "total_input_tokens": 100,
            "total_output_tokens": 50,
            "total_cache_read_tokens": 200,
            "models": [],
        }
        # Only alias_b has a cached report, while alias_a & alias_b are intentionally NOT pre-grouped
        self.mod._save_remote_stats_cache({
            "version": 1,
            "host_machine_ids": {"alias_a": "same-mid-123"},
            "reports": {"7": {"alias_b": {"fetched_at": "2026-12-31T00:00:00+00:00", "machine_id": "same-mid-123", "report": cached_report}}},
        })

        def all_fail_ssh(host, cmd, stdin_text=None, timeout=15):
            if host == "alias_a":
                return subprocess.CompletedProcess(["ssh"], 2, "", "invalid choice: 'stats'")
            return subprocess.CompletedProcess(["ssh"], 255, "", "down")

        with mock.patch.object(self.mod, "local_machine_id", return_value="local-mid"), \
             mock.patch.object(self.mod, "_resolve_ssh_endpoint", return_value=None), \
             mock.patch.object(self.mod, "_group_remote_hosts_for_stats", return_value=[["alias_a"], ["alias_b"]]), \
             mock.patch.object(self.mod, "ssh_run", side_effect=all_fail_ssh):
            rep = self.mod.collect_all_hosts_stats(days="7")
        hosts_map = {h["host"]: h for h in rep["hosts"]}
        self.assertIn("alias_b", hosts_map)
        self.assertEqual(hosts_map["alias_b"]["status"], "cached")
        self.assertEqual(hosts_map["alias_b"]["deduped_aliases"], ["alias_a"])
        self.assertEqual(rep["generations_count"], 2)

    def test_ssh_run_keepalive_and_tracked_child_cleanup(self) -> None:
        captured_argv: list[str] = []

        class FakePopen:
            def __init__(self, argv, **kwargs):
                captured_argv.extend(argv)
                self.pid = 999999
                self.returncode = 0
                self._polled = 0

            def communicate(self, input=None, timeout=None):
                return ("ok", "")

            def poll(self):
                return self._polled

        with mock.patch.object(self.mod.subprocess, "Popen", side_effect=FakePopen):
            res = self.mod.ssh_run("devbox", "echo hi", timeout=10)
        self.assertEqual(res.returncode, 0)
        self.assertIn("ServerAliveInterval=5", captured_argv)
        self.assertIn("ServerAliveCountMax=2", captured_argv)
        self.assertEqual(len(self.mod._ACTIVE_CHILDREN), 0)

        # Real short sleep child in its own session gets terminated cleanly by _terminate_tracked_children
        proc = subprocess.Popen(
            [sys.executable, "-c", "import time; time.sleep(30)"],
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            start_new_session=True,
        )
        self.mod._register_child_proc(proc, is_pgroup=True)
        self.mod._terminate_tracked_children()
        self.assertIsNotNone(proc.poll())
        self.assertEqual(len(self.mod._ACTIVE_CHILDREN), 0)


if __name__ == "__main__":
    unittest.main()
