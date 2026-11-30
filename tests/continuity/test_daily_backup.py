import importlib.util
import json
import os
from pathlib import Path
import plistlib
import subprocess
import tempfile
import unittest
from unittest.mock import patch

MODULE = Path(__file__).resolve().parents[2] / 'scripts/continuity/daily_backup.py'
spec = importlib.util.spec_from_file_location('daily_backup', MODULE)
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)


class BackupTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name).resolve()
        for name in ('source', 'state', 'external'):
            (self.root / name).mkdir(mode=0o700)
        self.runner = self.root / 'runner.sh'
        self.runner.write_text('#!/bin/sh\nexit 0\n')
        self.runner.chmod(0o700)
        self.config = dict(runner=str(self.runner), runner_dependencies_sha256={str(self.runner): m.digest(self.runner)}, source_dir=str(self.root/'source'), state_dir=str(self.root/'state'), external_mount=str(self.root), external_dir=str(self.root/'external'), retention_days=30, hour=3, minute=0, timezone='America/Sao_Paulo')
        self.config_path = self.root / 'config.json'
        self.config_path.write_text(json.dumps(self.config))
        self.config_path.chmod(0o600)

    def tearDown(self):
        self.temp.cleanup()

    def archive(self):
        path = self.root / 'source/test.pgdump.enc'
        path.write_bytes(b'encrypted fixture, not real production data')
        path.chmod(0o600)
        for suffix, content in [('.sha256',m.digest(path)+'  '+path.name+'\n'),('.manifest.txt','source_project_ref=wlqsjwofypqxwleacsvh\nvalidation=isolated networkless restore of essential eControl objects\n')]:
            side = Path(str(path)+suffix)
            side.write_text(content)
            side.chmod(0o600)
        return path

    def runner_result(self):
        path = self.archive()
        return subprocess.CompletedProcess([], 0, 'BACKUP_MINIMUM=PASS\nESSENTIAL_ECONTROL_RESTORE=PASS\nARCHIVE='+str(path)+'\n','')

    def test_config_and_runner_tamper(self):
        self.assertEqual(m.read_config(str(self.config_path))['hour'],3)
        self.runner.write_text('altered')
        with self.assertRaises(ValueError): m.read_config(str(self.config_path))

    def test_config_cannot_be_world_readable(self):
        self.config_path.chmod(0o644)
        with self.assertRaises(ValueError): m.read_config(str(self.config_path))

    def test_missing_external_mount_rejected(self):
        with self.assertRaises(ValueError): m.external_target(self.config)

    def test_checksum_tampering_rejected(self):
        path = self.archive()
        path.write_bytes(b'corrupt')
        with self.assertRaises(ValueError): m.verify_backup(path,path.parent)

    def test_copy_verified_private_idempotent_no_overwrite(self):
        path = self.archive()
        target = self.root/'external'
        m.copy_verified(path,target)
        m.copy_verified(path,target)
        self.assertEqual((target/path.name).stat().st_mode & 0o777,0o600)
        path.write_bytes(b'different')
        with self.assertRaises(ValueError): m.copy_verified(path,target)
        self.assertNotEqual(path.read_bytes(),(target/path.name).read_bytes())

    def test_retention_only_reports(self):
        path = self.archive()
        os.utime(path,(1,1))
        self.assertTrue(m.retention_inventory(path.parent,30)[0]['eligible_for_manual_review'])
        self.assertTrue(path.exists())

    def test_run_success_and_private_status(self):
        with patch.object(m.subprocess,'run',side_effect=lambda *a,**kw:self.runner_result()), patch.object(m,'external_target',return_value=self.root/'external'):
            m.run(self.config)
        status = json.loads((self.root/'state/last-run.json').read_text())
        self.assertEqual(status['status'],'pass')
        self.assertFalse(status['automatic_deletion'])
        self.assertTrue((self.root/'state/last-success.json').exists())
        self.assertEqual((self.root/'state/last-run.json').stat().st_mode & 0o777,0o600)
        self.assertEqual(m.digest(self.root/'source/test.pgdump.enc'),m.digest(self.root/'external/test.pgdump.enc'))

    def test_external_failure_preserves_local_backup(self):
        with patch.object(m.subprocess,'run',side_effect=lambda *a,**kw:self.runner_result()), patch.object(m,'external_target',side_effect=ValueError('private destination unavailable')):
            with self.assertRaises(ValueError): m.run(self.config)
        status = (self.root/'state/last-run.json').read_text()
        self.assertEqual(json.loads(status)['status'],'failed')
        self.assertNotIn('private destination',status)
        self.assertTrue((self.root/'source/test.pgdump.enc').exists())
        self.assertFalse((self.root/'state/last-success.json').exists())

    def test_runner_failure_not_reported_as_success_or_logged(self):
        with patch.object(m.subprocess,'run',side_effect=subprocess.CalledProcessError(1,[],output='secret-test-value')):
            with self.assertRaises(subprocess.CalledProcessError): m.run(self.config)
        status=(self.root/'state/last-run.json').read_text()
        self.assertEqual(json.loads(status)['status'],'failed')
        self.assertNotIn('secret-test-value',status)

    def test_failure_history_and_alert_are_safe(self):
        error = subprocess.CalledProcessError(7, [], output='secret-value', stderr='FAIL: Docker Engine unavailable\nsecret-value')
        with patch.object(m.subprocess, 'run', side_effect=error):
            with self.assertRaises(subprocess.CalledProcessError): m.run(self.config)
        history = list((self.root/'state').glob('run-*.json'))
        self.assertEqual(len(history), 1)
        self.assertNotIn('secret-value', history[0].read_text())
        status = json.loads(history[0].read_text())
        self.assertEqual(status['failure_code'], 'docker_unavailable')
        self.assertEqual(status['runner_exit_code'], 7)
        self.assertTrue(json.loads((self.root/'state/failure-alert.json').read_text())['active'])
        # A later successful run resolves the alert but keeps the failure history.
        with patch.object(m.subprocess,'run',side_effect=lambda *a,**kw:self.runner_result()), patch.object(m,'external_target',return_value=self.root/'external'):
            m.run(self.config)
        self.assertEqual(len(list((self.root/'state').glob('run-*.json'))), 2)
        self.assertFalse(json.loads((self.root/'state/failure-alert.json').read_text())['active'])

    def test_unknown_diagnostic_cannot_leak_credentials(self):
        error = subprocess.CalledProcessError(1, [], stderr='FAIL: secret-value')
        self.assertEqual(m.safe_failure(error)['failure_code'], 'runner_unclassified')
        self.assertNotIn('secret-value', json.dumps(m.safe_failure(error)))

    def test_onedrive_copy_never_claims_cloud_success(self):
        self.config['external_kind']='onedrive'
        with patch.object(m.subprocess,'run',side_effect=lambda *a,**kw:self.runner_result()), patch.object(m,'external_target',return_value=self.root/'external'):
            outcome=m.run(self.config)
        self.assertEqual(outcome,'cloud_verification_pending')
        self.assertTrue((self.root/'state/last-local-success.json').exists())
        self.assertFalse((self.root/'state/last-success.json').exists())

    def test_concurrent_run_is_rejected(self):
        lock_path=self.root/'state/backup.lock'
        with lock_path.open('w') as lock:
            m.fcntl.flock(lock,m.fcntl.LOCK_EX | m.fcntl.LOCK_NB)
            with patch.object(m.subprocess,'run') as execute:
                with self.assertRaises(BlockingIOError): m.run(self.config)
                execute.assert_not_called()

    def test_external_symlink_is_rejected(self):
        path=self.archive()
        target=self.root/'external'
        (target/path.name).symlink_to(path)
        with self.assertRaises(ValueError): m.copy_verified(path,target)

    def test_prepare_disabled_schedule(self):
        output=self.root/'prepared.plist'
        readlink=os.readlink
        with patch.object(m.os,'readlink',side_effect=lambda p,*a,**k: '/var/db/timezone/zoneinfo/America/Sao_Paulo' if str(p)=='/etc/localtime' else readlink(p,*a,**k)):
            m.prepare_schedule(self.config,str(self.config_path),str(output))
        config=plistlib.loads(output.read_bytes())
        self.assertEqual(config['StartCalendarInterval'],{'Hour':3,'Minute':0})
        self.assertFalse(config['RunAtLoad'])
        self.assertTrue(config['Disabled'])
        self.assertEqual(config['ProgramArguments'][-1],str(self.config_path))
        with patch.object(m.os,'readlink',return_value='/var/db/timezone/zoneinfo/UTC'):
            with self.assertRaises(ValueError):m.prepare_schedule(self.config,str(self.config_path),str(self.root/'other.plist'))


if __name__=='__main__': unittest.main()
