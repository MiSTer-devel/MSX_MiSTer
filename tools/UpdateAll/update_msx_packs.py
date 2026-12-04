#!/usr/bin/env python3
"""MSX core for MiSTer: download the pack tools from GitHub and build the SD card files.

Run it through update_msx_packs.bat (Windows) or update_msx_packs.sh (Linux, macOS); both check
for Python first. The script updates itself, downloads the machine definitions, the cartridge
definitions and the public ROMs, then builds the FW packs, the machine packs and the mapper
database.

Folders next to the script:
  ROM/       your BIOS and firmware dumps (any subfolders); the script never changes it
  tools/     scripts, definitions and public ROMs from GitHub; overwritten on every update
  MSX/       the result, copy its contents to /media/fat/games/MSX/ on the SD card
  reports/   what was built and what is missing

Only the Python standard library is used.
"""
import argparse
import concurrent.futures
import hashlib
import json
import os
import shutil
import ssl
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

MIN_PYTHON = (3, 8)
REPO = 'MiSTer-devel/MSX_MiSTer'
BRANCH = 'main'
USER_AGENT = 'MSX-update-msx-packs'

# repository folder -> local folder; tests/, video/ and .gitignore are not taken
SYNC = [
    ('tools/UpdateAll/', ''),
    ('tools/CreateMSXpack/', 'tools/CreateMSXpack/'),
    ('tools/CreateCRC/', 'tools/CreateCRC/'),
]
SKIP_PARTS = {'tests', 'video', '__pycache__', '.gitignore'}
SELF = 'update_msx_packs.py'

MANIFEST = '.update_msx_packs.json'
OLD_MANIFEST = '.update_all.json'   # the script was named update_all before
PACK_DIR = 'tools/CreateMSXpack'
CRC_DIR = 'tools/CreateCRC'
PUBLIC_ROM_DIR = 'tools/CreateMSXpack/ROM'

ROOT = os.path.dirname(os.path.abspath(__file__))


def local(rel):
    return os.path.join(ROOT, *rel.split('/'))


def blob_sha(data):
    """Git blob id, the same value the repository tree lists."""
    return hashlib.sha1(b'blob %d\0' % len(data) + data).hexdigest()


def file_sha(path):
    try:
        with open(path, 'rb') as f:
            return blob_sha(f.read())
    except OSError:
        return None


def write_file(path, data, executable=False):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    tmp = path + '.tmp'
    with open(tmp, 'wb') as f:
        f.write(data)
    if executable and os.name != 'nt':
        os.chmod(tmp, 0o755)
    os.replace(tmp, path)


def load_manifest():
    for name in (MANIFEST, OLD_MANIFEST):
        try:
            with open(local(name), encoding='utf-8') as f:
                return json.load(f)
        except (OSError, ValueError):
            pass
    return {}


def save_manifest(m):
    write_file(local(MANIFEST), json.dumps(m, indent=1, sort_keys=True).encode('utf-8'))
    if os.path.isfile(local(OLD_MANIFEST)):
        os.remove(local(OLD_MANIFEST))


# ---------------------------------------------------------------- sources

def ssl_context():
    """System certificates, plus the certifi bundle when that package is installed."""
    ctx = ssl.create_default_context()
    try:
        import certifi
        ctx.load_verify_locations(certifi.where())
    except (ImportError, OSError):
        pass
    return ctx


SSL_HINT = '''  The certificate of the server could not be verified. On Windows the root certificate is often
  not in the certificate store yet: open https://github.com once in Edge or Chrome, or install
  certifi ("py -m pip install certifi"), then run the script again.'''


class GitHubSource:
    def __init__(self, repo, branch):
        self.repo = repo
        self.branch = branch
        self.ctx = ssl_context()

    def _get(self, url, accept=None):
        headers = {'User-Agent': USER_AGENT}
        if accept:
            headers['Accept'] = accept
        tries = 4
        for attempt in range(tries):
            try:
                req = urllib.request.Request(url, headers=headers)
                with urllib.request.urlopen(req, timeout=60, context=self.ctx) as r:
                    return r.read()
            except urllib.error.HTTPError as e:
                if e.code in (403, 404, 429) or attempt == tries - 1:
                    raise
            except (urllib.error.URLError, OSError):
                if attempt == tries - 1:
                    raise
            time.sleep(2 * (attempt + 1))

    def commit(self):
        url = f'https://api.github.com/repos/{self.repo}/commits/{urllib.parse.quote(self.branch)}'
        return self._get(url, 'application/vnd.github.sha').decode('ascii').strip()

    def files(self, commit):
        url = f'https://api.github.com/repos/{self.repo}/git/trees/{commit}?recursive=1'
        tree = json.loads(self._get(url, 'application/vnd.github+json'))
        if tree.get('truncated'):
            raise RuntimeError('the repository tree listing from GitHub is truncated')
        return {e['path']: (e['sha'], e['mode']) for e in tree['tree'] if e['type'] == 'blob'}

    def read(self, commit, path, sha):
        url = f'https://raw.githubusercontent.com/{self.repo}/{commit}/{urllib.parse.quote(path)}'
        return self._get(url)

    def describe(self):
        return f'github.com/{self.repo} ({self.branch})'


class LocalGitSource:
    """A local git clone instead of GitHub (for testing changes before they are pushed)."""

    def __init__(self, path, rev):
        self.path = path
        self.rev = rev

    def _git(self, *args):
        return subprocess.run(['git', '-C', self.path] + list(args), check=True,
                              stdout=subprocess.PIPE).stdout

    def commit(self):
        return self._git('rev-parse', self.rev + '^{commit}').decode('ascii').strip()

    def files(self, commit):
        out = {}
        for rec in self._git('ls-tree', '-r', '-z', commit).split(b'\0'):
            if rec:
                meta, path = rec.split(b'\t', 1)
                mode, typ, sha = meta.decode('ascii').split()
                if typ == 'blob':
                    out[path.decode('utf-8')] = (sha, mode)
        return out

    def read(self, commit, path, sha):
        return self._git('cat-file', 'blob', sha)

    def describe(self):
        return f'{self.path} ({self.rev})'


# ---------------------------------------------------------------- update

def wanted(remote):
    """Repository files to keep locally: {local path: (repository path, sha, mode)}."""
    out = {}
    for path, (sha, mode) in remote.items():
        for prefix, dest in SYNC:
            if path.startswith(prefix):
                rest = path[len(prefix):]
                if not SKIP_PARTS.intersection(rest.split('/')):
                    out[dest + rest] = (path, sha, mode)
                break
    return out


def sync(source, commit, remote, only=None):
    """Bring the local files to the repository state. Returns the local paths that changed."""
    want = wanted(remote)
    if only is not None:
        want = {k: v for k, v in want.items() if k in only}
    todo = {rel: v for rel, v in want.items() if file_sha(local(rel)) != v[1]}

    def fetch(item):
        rel, (path, sha, mode) = item
        data = source.read(commit, path, sha)
        if blob_sha(data) != sha:
            raise RuntimeError(f'{path}: downloaded content does not match the repository')
        write_file(local(rel), data, mode == '100755')
        return rel

    changed = []
    if todo:
        print(f'  downloading {len(todo)} file(s)')
        with concurrent.futures.ThreadPoolExecutor(8) as pool:
            for rel in pool.map(fetch, sorted(todo.items())):
                changed.append(rel)
    if only is None:
        m = load_manifest()
        for rel in sorted(set(m.get('files', {})) - set(want)):
            p = local(rel)
            if os.path.isfile(p):
                os.remove(p)
                print(f'  removed {rel} (no longer in the repository)')
                remove_empty_dirs(os.path.dirname(p))
        m['files'] = {rel: v[1] for rel, v in want.items()}
        m['commit'] = commit
        save_manifest(m)
    return changed


def remove_empty_dirs(path):
    while os.path.normcase(path) != os.path.normcase(ROOT) and os.path.isdir(path) and not os.listdir(path):
        os.rmdir(path)
        path = os.path.dirname(path)


def update(args):
    """Download the tools. Returns False when the script itself was replaced and restarted."""
    if args.local_repo:
        source = LocalGitSource(os.path.abspath(args.local_repo), args.branch)
    else:
        source = GitHubSource(args.repo, args.branch)
    print(f'Checking {source.describe()}')
    try:
        commit = args.commit or source.commit()
        remote = source.files(commit)
    except Exception as e:  # network, rate limit, git
        if os.path.isdir(local(PACK_DIR)):
            print(f'  WARNING: cannot reach the repository ({e}); using the files already downloaded')
            if 'CERTIFICATE_VERIFY_FAILED' in str(e):
                print(SSL_HINT)
            return True
        print(f'ERROR: cannot reach the repository ({e}) and nothing has been downloaded yet.')
        if 'CERTIFICATE_VERIFY_FAILED' in str(e):
            print(SSL_HINT)
        sys.exit(1)

    try:
        if not args.restarted:
            launchers = {rel for rel in wanted(remote) if '/' not in rel}
            if SELF in sync(source, commit, remote, only=launchers):
                print('  update_msx_packs.py was updated, starting the new version', flush=True)
                argv = sys.argv[1:] + ['--restarted', '--commit', commit]
                sys.exit(subprocess.call([sys.executable, local(SELF)] + argv))
        old = load_manifest().get('commit')
        sync(source, commit, remote)
    except Exception as e:
        print(f'ERROR: download failed ({e}). Run the script again, it continues where it stopped.')
        if 'CERTIFICATE_VERIFY_FAILED' in str(e):
            print(SSL_HINT)
        sys.exit(1)
    print(f'  up to date, commit {commit[:8]}' + ('' if old in (None, commit) else f' (was {old[:8]})'))
    return True


# ---------------------------------------------------------------- build

def run_step(name, cmd, cwd, log_dir, summary=None):
    """Run one tool, its output goes to reports/<name>.log. Returns True on success."""
    log = os.path.join(log_dir, name + '.log')
    print(f'{name}: ', end='', flush=True)
    with open(log, 'w', encoding='utf-8', errors='replace') as f:
        r = subprocess.run(cmd, cwd=cwd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                           universal_newlines=True, errors='replace')
        f.write(r.stdout)
    lines = [l for l in r.stdout.splitlines() if l.strip()]
    if r.returncode != 0:
        print(f'FAILED (exit code {r.returncode}), log: {log}')
        for l in lines[-15:]:
            print('    ' + l)
        return False
    print(summary() if summary else lines[-1] if lines else 'done')
    return True


def build(args):
    py = sys.executable
    pack = local(PACK_DIR)
    crc = local(CRC_DIR)
    if not os.path.isfile(os.path.join(pack, 'createComp.py')):
        sys.exit('ERROR: the pack tools are missing, run the script without --offline first.')

    user_roms = [local('ROM')] + [os.path.abspath(d) for d in args.rom_dir]
    os.makedirs(user_roms[0], exist_ok=True)
    for d in user_roms[1:]:
        if not os.path.isdir(d):
            sys.exit(f'ERROR: ROM folder not found: {d}')
    rom_args = []
    for d in [local(PUBLIC_ROM_DIR)] + user_roms:
        rom_args += ['--rom-dir', d]

    reports = local('reports')
    os.makedirs(reports, exist_ok=True)
    stage = local('.build')
    shutil.rmtree(stage, ignore_errors=True)
    os.makedirs(stage)

    print()
    print('Building, ROMs from: ' + ', '.join(user_roms))
    fw_names = lambda: ', '.join(sorted(n[:-4] for n in os.listdir(stage) if n.lower().endswith('.msx'))) or 'nothing built'
    ok = run_step('createDev', [py, 'createDev.py', '--output-dir', stage] + rom_args, pack, reports, fw_names)
    ok &= run_step('createComp', [py, 'createComp.py', '--output-dir', stage,
                                  '--report', os.path.join(reports, 'createComp_report.txt')] + rom_args,
                   pack, reports)

    # ready-made database first, so a failed rebuild still leaves one
    db = os.path.join(stage, 'vampier.db')
    shutil.copyfile(os.path.join(crc, 'vampier.db'), db)
    if args.no_db_build:
        print('createDB: skipped, the ready-made vampier.db is used')
    elif not run_step('createDB', [py, 'createDB.py', '--output', db,
                                   '--report', os.path.join(reports, 'createDB_report.md')], crc, reports,
                       lambda: f'{os.path.getsize(db) // 8} ROMs in vampier.db'):
        shutil.copyfile(os.path.join(crc, 'vampier.db'), db)
        print('    the ready-made vampier.db is used instead')
        ok = False

    publish(stage, os.path.abspath(args.output))
    shutil.rmtree(stage, ignore_errors=True)
    return ok


def publish(stage, out):
    """Copy the result to the output folder; remove only files an earlier run put there."""
    new = set()
    for root, _, files in os.walk(stage):
        for n in files:
            new.add(os.path.relpath(os.path.join(root, n), stage).replace(os.sep, '/'))
    m = load_manifest()
    prev = m.get('output', {})
    for rel in sorted(set(prev.get('files', [])) - new) if prev.get('dir') == out else []:
        p = os.path.join(out, *rel.split('/'))
        if os.path.isfile(p):
            os.remove(p)
            remove_empty_dirs(os.path.dirname(p))
    for rel in sorted(new):
        dst = os.path.join(out, *rel.split('/'))
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        shutil.copyfile(os.path.join(stage, *rel.split('/')), dst)
    m['output'] = {'dir': out, 'files': sorted(new)}
    save_manifest(m)

    packs = [rel for rel in new if rel.lower().endswith('.msx')]
    fw = sum('/' not in rel for rel in packs)
    machines = len(packs) - fw
    print()
    print(f'Result in {out}: {fw} FW pack(s), {machines} machine pack(s), vampier.db')
    print('Copy its contents to /media/fat/games/MSX/ on the SD card.')
    print(f'Which machines were not built and which ROMs they miss: {local("reports/createComp_report.txt")}')


# ---------------------------------------------------------------- main

def main():
    if sys.version_info < MIN_PYTHON:
        sys.exit('ERROR: Python %d.%d or newer is needed, this is %s' % (MIN_PYTHON + (sys.version.split()[0],)))
    ap = argparse.ArgumentParser(description='Download the MSX pack tools and build the SD card files.')
    ap.add_argument('--rom-dir', action='append', default=[], metavar='DIR',
                    help='another folder with BIOS ROM dumps, may be repeated (ROM/ next to the script is always used)')
    ap.add_argument('--output', default=local('MSX'), metavar='DIR',
                    help='where to put the result (default: MSX/ next to the script)')
    ap.add_argument('--offline', action='store_true', help='do not download anything, build from the local files')
    ap.add_argument('--no-build', action='store_true', help='only download, do not build')
    ap.add_argument('--no-db-build', action='store_true',
                    help='use the ready-made vampier.db instead of building it from romdb.vampier.net')
    ap.add_argument('--repo', default=REPO, help='GitHub repository (default: %(default)s)')
    ap.add_argument('--branch', default=BRANCH, help='branch or revision (default: %(default)s)')
    ap.add_argument('--local-repo', metavar='PATH', help='take the files from a local git clone instead of GitHub')
    ap.add_argument('--restarted', action='store_true', help=argparse.SUPPRESS)
    ap.add_argument('--commit', help=argparse.SUPPRESS)
    args = ap.parse_args()

    # only the copy at <repository>/tools/UpdateAll; any other folder is fine, even inside a git tree
    tools_dir = os.path.dirname(ROOT)
    if (os.path.basename(ROOT) == 'UpdateAll' and os.path.basename(tools_dir) == 'tools'
            and os.path.exists(os.path.join(tools_dir, '..', '.git'))):
        sys.exit('ERROR: this is the copy inside the repository. Copy update_msx_packs.* to a folder of its own '
                 'and run it there.')

    print(f'MSX pack tools, folder {ROOT}')
    if not args.offline:
        update(args)
    if args.no_build:
        return 0
    return 0 if build(args) else 1


if __name__ == '__main__':
    sys.exit(main())
