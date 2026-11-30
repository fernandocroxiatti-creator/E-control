#!/usr/bin/env python3
"""Local encrypted-backup orchestration. No deletion, remote credentials or shell commands."""
import argparse
import datetime as dt
import fcntl
import hashlib
import json
import os
from pathlib import Path
import plistlib
import shutil
import stat
import subprocess
import uuid
import tempfile


def digest(path):
    h = hashlib.sha256()
    with open(path, 'rb') as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b''):
            h.update(block)
    return h.hexdigest()


def private_path(value, directory=False):
    path = Path(value)
    if not path.is_absolute() or path.resolve() != path or path.is_symlink():
        raise ValueError('Absolute non-symlink path required')
    info = path.stat()
    expected = stat.S_ISDIR if directory else stat.S_ISREG
    if not expected(info.st_mode) or info.st_uid != os.getuid() or info.st_mode & 0o077:
        raise ValueError('Private user-owned path required')
    return path


def read_config(path):
    config_path = private_path(path)
    config = json.loads(config_path.read_text())
    for key in ('retention_days', 'hour', 'minute'):
        if type(config.get(key)) is not int:
            raise ValueError('Explicit integer policy required')
    if config['retention_days'] < 1 or not 0 <= config['hour'] <= 23 or not 0 <= config['minute'] <= 59:
        raise ValueError('Invalid retention or schedule')
    if config.get('timezone') != 'America/Sao_Paulo':
        raise ValueError('Reviewed timezone required')
    for key in ('source_dir', 'state_dir'):
        private_path(config[key], directory=True)
    runner = Path(config['runner'])
    if not runner.is_absolute() or runner.resolve() != runner or not runner.is_file() or runner.stat().st_uid != os.getuid() or runner.stat().st_mode & 0o022:
        raise ValueError('Trusted user-owned runner required')
    pins = config.get('runner_dependencies_sha256', {})
    if not pins or str(runner) not in pins:
        raise ValueError('Reviewed runner and dependencies must be pinned')
    for name, sha in pins.items():
        path = Path(name)
        if not path.is_absolute() or path.resolve() != path or not path.is_file() or path.stat().st_uid != os.getuid() or path.stat().st_mode & 0o022 or digest(path) != sha:
            raise ValueError('Backup runner integrity mismatch')
    return config


def atomic_json(path, data):
    fd, temp = tempfile.mkstemp(prefix='.status-', dir=path.parent)
    try:
        with os.fdopen(fd, 'w') as stream:
            json.dump(data, stream, ensure_ascii=False, indent=2)
            stream.write('\n')
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(temp, path)
    finally:
        if os.path.exists(temp):
            os.unlink(temp)  # Only this process's unpublished temporary file.


def retention_inventory(root, days, now=None):
    cutoff = (now or dt.datetime.now(dt.timezone.utc)).timestamp() - days * 86400
    return [{'file': p.name, 'eligible_for_manual_review': p.stat().st_mtime < cutoff}
            for p in sorted(root.glob('*.pgdump.enc')) if p.is_file() and not p.is_symlink()]


def verify_backup(archive, source):
    if archive.parent != source or archive.is_symlink() or not archive.name.endswith('.pgdump.enc'):
        raise ValueError('Unexpected archive location')
    private_path(str(archive))
    checksum = private_path(str(archive) + '.sha256')
    manifest = private_path(str(archive) + '.manifest.txt')
    if checksum.read_text().split()[0] != digest(archive):
        raise ValueError('Archive checksum mismatch')
    text = manifest.read_text()
    if 'source_project_ref=wlqsjwofypqxwleacsvh' not in text or 'isolated networkless restore of essential eControl objects' not in text:
        raise ValueError('Missing reviewed recovery evidence')
    return checksum, manifest


def external_target(config):
    if config.get('external_kind') == 'onedrive':
        root = Path(config['onedrive_root'])
        destination = Path(config['external_dir'])
        expected_parent = Path.home() / 'Library/CloudStorage'
        if root.parent != expected_parent or not root.name.startswith('OneDrive-') or root.resolve() != root or not root.is_dir() or root not in destination.parents:
            raise ValueError('Approved OneDrive sync root required')
        return private_path(str(destination), directory=True)
    mount = Path(config['external_mount'])
    destination = Path(config['external_dir'])
    if not mount.is_absolute() or mount.resolve() != mount or not os.path.ismount(mount):
        raise ValueError('Approved external mount unavailable')
    if mount.stat().st_dev == Path(config['source_dir']).stat().st_dev:
        raise ValueError('External copy must use a different mounted device')
    if mount not in destination.parents:
        raise ValueError('Destination must be inside approved external mount')
    return private_path(str(destination), directory=True)


def copy_verified(source, target):
    destination = target / source.name
    if destination.exists() or destination.is_symlink():
        private_path(str(destination))
        if digest(destination) != digest(source):
            raise ValueError('Existing external artifact differs; refusing overwrite')
        return
    fd, temp = tempfile.mkstemp(prefix='.copy-', dir=target)
    try:
        with os.fdopen(fd, 'wb') as output, source.open('rb') as incoming:
            shutil.copyfileobj(incoming, output)
            output.flush()
            os.fsync(output.fileno())
        if digest(Path(temp)) != digest(source):
            raise ValueError('External verification failed')
        source_stat = source.stat()
        os.utime(temp, ns=(source_stat.st_atime_ns, source_stat.st_mtime_ns))
        os.link(temp, destination)  # Atomic publish without replacing existing files.
    finally:
        if os.path.exists(temp):
            os.unlink(temp)


# Exact allowlist only: subprocess output may contain credentials or private data.
SAFE_RUNNER_FAILURES = {
    'Docker Engine unavailable': 'docker_unavailable',
    'Production pooler did not pass the credential-free TLS and startup preflight': 'tls_preflight_failed',
    'credential retrieval from the protected source failed': 'keychain_read_failed',
    'credential retrieval returned an empty value': 'keychain_empty',
    'read-only TLS Production target probe failed': 'readonly_probe_failed',
    'read-only TLS Production target probe did not satisfy all approved conditions': 'target_validation_failed',
    'encrypted Production dump failed; no backup file was published': 'encrypted_dump_failed',
    'encrypted archive did not decrypt to a valid custom PostgreSQL catalog': 'archive_validation_failed',
    'isolated Supabase PostgreSQL did not stabilize': 'restore_startup_failed',
    'isolated essential-object restore failed; no remote change was made': 'essential_restore_failed',
    'isolated restore is missing essential eControl operational objects': 'essential_objects_missing',
}


def safe_failure(error):
    details = {'error_type': type(error).__name__}
    if isinstance(error, subprocess.CalledProcessError):
        details['runner_exit_code'] = error.returncode
        details['failure_code'] = 'runner_unclassified'
        for output in (error.stdout, error.stderr):
            if isinstance(output, str):
                for line in output.splitlines():
                    if line.startswith('FAIL: ') and line[6:] in SAFE_RUNNER_FAILURES:
                        details['failure_code'] = SAFE_RUNNER_FAILURES[line[6:]]
    elif isinstance(error, subprocess.TimeoutExpired):
        details['failure_code'] = 'runner_timeout'
    else:
        details['failure_code'] = 'orchestration_failed'
    return details


def run(config):
    state = Path(config['state_dir'])
    source = Path(config['source_dir'])
    lock_fd = os.open(state / 'backup.lock', os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW, 0o600)
    with os.fdopen(lock_fd, 'w') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        run_id = uuid.uuid4().hex
        status = {'run_id': run_id, 'started_utc': dt.datetime.now(dt.timezone.utc).isoformat(), 'status': 'running',
                  'scope': 'logical DB and essential isolated restore; Storage bytes not included',
                  'automatic_deletion': False}
        atomic_json(state / 'last-run.json', status)
        try:
            # The reviewed Keychain runner obtains secrets itself; none are passed in arguments.
            result = subprocess.run([config['runner']], capture_output=True, text=True, timeout=21600, check=True)
            if 'BACKUP_MINIMUM=PASS' not in result.stdout or 'ESSENTIAL_ECONTROL_RESTORE=PASS' not in result.stdout:
                raise ValueError('Backup runner did not confirm success')
            paths = [line.removeprefix('ARCHIVE=') for line in result.stdout.splitlines() if line.startswith('ARCHIVE=')]
            if len(paths) != 1:
                raise ValueError('Runner archive result missing')
            archive = Path(paths[0])
            _, manifest = verify_backup(archive, source)
            if archive.stat().st_mtime < dt.datetime.fromisoformat(status['started_utc']).timestamp() - 2:
                raise ValueError('Runner returned a stale archive')
            status['local_backup'] = 'checksum and essential restore verified'
            target = external_target(config)
            copy_verified(archive, target)
            copy_verified(manifest, target)
            # External checksum is portable; no local directory or personal path is written.
            checksum_text = digest(archive) + '  ' + archive.name + '\n'
            external_checksum = target / (archive.name + '.sha256')
            if external_checksum.exists() or external_checksum.is_symlink():
                private_path(str(external_checksum))
                if external_checksum.read_text() != checksum_text:
                    raise ValueError('External checksum differs')
            else:
                fd = os.open(external_checksum, os.O_CREAT | os.O_EXCL | os.O_WRONLY | os.O_NOFOLLOW, 0o600)
                with os.fdopen(fd, 'w') as stream:
                    stream.write(checksum_text)
                    stream.flush()
                    os.fsync(stream.fileno())
            cloud_pending = config.get('external_kind') == 'onedrive'
            status.update(status='cloud_verification_pending' if cloud_pending else 'pass', archive=archive.name, sha256=digest(archive), external_copy='OneDrive local cache checksum verified; cloud verification required' if cloud_pending else 'checksum verified')
            atomic_json(state / 'retention-review.json', {
                'days': config['retention_days'], 'deletion_authorized': False,
                'local': retention_inventory(source, config['retention_days']),
                'external': retention_inventory(target, config['retention_days'])})
            atomic_json(state / ('last-local-success.json' if cloud_pending else 'last-success.json'), status)
        except Exception as error:
            # Do not persist subprocess output, credentials, remote paths or raw error messages.
            status.update(status='failed', **safe_failure(error))
            raise
        finally:
            status['finished_utc'] = dt.datetime.now(dt.timezone.utc).isoformat()
            atomic_json(state / 'last-run.json', status)
            atomic_json(state / ('run-' + run_id + '.json'), status)
            atomic_json(state / 'failure-alert.json', {
                'active': status['status'] == 'failed', 'run_id': run_id,
                'finished_utc': status['finished_utc'],
                'failure_code': status.get('failure_code'),
                'delivery': 'native launcher displays local dialog on nonzero exit',
            })
        return status['status']


def prepare_schedule(config, config_path, output):
    if os.readlink('/etc/localtime') != '/var/db/timezone/zoneinfo/America/Sao_Paulo':
        # launchd calendar uses system timezone, not the child's TZ environment.
        raise ValueError('Verify macOS system timezone before preparing calendar schedule')
    import sys
    program = [sys.executable, str(Path(__file__).resolve()), 'run', str(Path(config_path).resolve())]
    document = {'Label': 'br.com.econtroll.daily-backup', 'ProgramArguments': program,
                'StartCalendarInterval': {'Hour': config['hour'], 'Minute': config['minute']},
                'ProcessType': 'Background', 'RunAtLoad': False, 'Disabled': True,
                'StandardOutPath': str(Path(config['state_dir']) / 'scheduler.log'),
                'StandardErrorPath': str(Path(config['state_dir']) / 'scheduler-error.log')}
    with open(output, 'xb') as stream:
        os.chmod(output, 0o600)
        plistlib.dump(document, stream)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('action', choices=['run', 'check', 'prepare-schedule'])
    parser.add_argument('config')
    parser.add_argument('--output')
    args = parser.parse_args()
    os.umask(0o077)
    try:
        config = read_config(args.config)
        if args.action == 'run':
            outcome = run(config)
            if outcome == 'cloud_verification_pending':
                print('PENDING: encrypted local backup and OneDrive cache verified; remote sync not yet verified')
                return
        elif args.action == 'check':
            external_target(config)
        else:
            if not args.output:
                raise ValueError('Output path required')
            prepare_schedule(config, args.config, args.output)
        print('PASS: ' + args.action)
    except Exception as error:
        print('FAIL: ' + type(error).__name__ + '; inspect configuration and private last-run status')
        raise SystemExit(1)


if __name__ == '__main__':
    main()
