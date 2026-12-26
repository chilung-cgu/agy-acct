from __future__ import annotations

import contextlib
import datetime as dt
import importlib.machinery
import importlib.util
import io
import json
import os
import plistlib
import stat
import subprocess
import sys
import tempfile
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
            self.mod.ACTIVE_TOKEN_FILE,
            self.mod.APP2_TOKEN_FILE,
            self.mod.config_file_path(),
            self.mod.launchd_kc_plist_path(),
            self.mod.quota_cache_path(),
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
        for cmd in ("list", "status", "all-status", "use", "set", "sync", "add", "save", "rm", "hosts", "init"):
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
import json, os, sys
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
                                "reset_time": "2026-12-24T01:54:34Z",
                                "description": "",
                            }},
                            {{
                                "id": "gemini-5h",
                                "name": "Five Hour Limit Remaining",
                                "window": "5h",
                                "remaining_fraction": 1.0,
                                "reset_time": "2026-12-17T06:54:34Z",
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
        gem_5h_desc: str = "",
        claude_rf: float | None = 1.0,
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
            b["ready"] = self.mod._is_bucket_ready(b)
            gem_buckets.append(b)
        b5 = {
            "id": "gemini-5h",
            "name": "Five Hour Limit Remaining",
            "window": "5h",
            "remaining_fraction": gem_5h_rf,
            "reset_time": "2026-12-27T05:00:00Z",
            "disabled": False,
            "description": gem_5h_desc,
        }
        b5["ready"] = self.mod._is_bucket_ready(b5)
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
            "fetched_at": "2026-12-26T00:00:00+00:00",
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
            self._make_quota_entry("t2_ready_a", gem_weekly_rf=1.0, gem_weekly_reset="2026-12-26T00:00:00Z", gem_weekly_desc=""),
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
        now_iso = dt.datetime.now(dt.timezone.utc).isoformat()
        specs = [
            ("z_ready", 1.0, "2026-12-26T00:00:00Z", "", 1.0, "", 0.20),
            ("a_tiny", 0.003, "2026-12-27T01:00:00Z", "used", 0.003, "used", 0.90),
            ("m_soon", 0.30, "2026-12-27T05:00:00Z", "used", 0.80, "used", 0.50),
            ("b_later", 0.85, "2026-12-30T05:00:00Z", "used", 0.85, "used", 0.10),
        ]
        cache_accounts = {}
        for alias, w_rf, w_reset, w_desc, h_rf, h_desc, c_rf in specs:
            rt = f"rt-{alias}"
            self._seed_quota_account(alias, f"{alias}@example.com", rt)
            obj = {"auth_method": "consumer", "id_token_email": f"{alias}@example.com", "token": {"refresh_token": rt}}
            entry = self._make_quota_entry(
                alias,
                gem_weekly_rf=w_rf,
                gem_weekly_reset=w_reset,
                gem_weekly_desc=w_desc,
                gem_5h_rf=h_rf,
                gem_5h_desc=h_desc,
                claude_rf=c_rf,
            )
            entry["fetched_at"] = now_iso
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


if __name__ == "__main__":
    unittest.main()
