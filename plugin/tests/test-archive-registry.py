#!/usr/bin/env python3
import copy
import importlib.util
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

SCRIPT = Path(__file__).resolve().parents[1] / 'scripts/archive_registry.py'
spec = importlib.util.spec_from_file_location('archive_registry', SCRIPT)
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)
Registry, RegistryError = module.Registry, module.RegistryError


class ArchiveRegistryTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.base = Path(self.tmp.name)
        self.data = {'version': 1, 'targets': []}
        for tid, parent in [('root', None), ('a', 'root'), ('b', 'root'), ('leaf', 'a'), ('other', None)]:
            directory = self.base / tid
            directory.mkdir()
            (directory / 'output').mkdir()
            (directory / 'config.yaml').write_text('filters: []\n')
            (directory / 'index.json').write_text(json.dumps({'version': '1.0', 'emails': {}}))
            self.data['targets'].append({
                'id': tid, 'parent_id': parent, 'workspace': str(directory),
                'config_file': str(directory / 'config.yaml'), 'output_dir': str(directory / 'output'),
                'index_file': str(directory / 'index.json'), 'purpose': tid, 'filter_axis': 'descriptive only'})
        self.registry_path = self.base / 'archives.json'
        self.save_registry()

    def save_registry(self):
        self.registry_path.write_text(json.dumps(self.data))

    def index(self, tid, emails):
        (self.base / tid / 'index.json').write_text(json.dumps({'version': '1.0', 'emails': emails}))

    def candidate(self, mid, matches):
        return {'message_id': mid, 'matched_target_ids': matches}

    def test_organizational_tree_ignores_sibling_directory_layout(self):
        registry = Registry.load(self.registry_path)
        self.assertEqual(registry.ancestors('leaf'), ['leaf', 'a', 'root'])
        self.assertEqual(registry.component('a'), ('root', ['a', 'b', 'leaf', 'root']))
        self.assertEqual(len(registry.inventory()), 5)

    def test_377_index_entries_27_files_all_history_prevents_recapture(self):
        entries = {f'<m{i}@example.invalid>': {'file': f'{i}.md', 'date': '2026-08-10'} for i in range(377)}
        self.index('root', entries)
        for i in range(27):
            (self.base / 'root/output' / f'{i}.md').write_text('body')
        registry = Registry.load(self.registry_path)
        snapshot = registry.snapshot('a')
        self.assertEqual(snapshot['unique_message_ids'], 377)
        self.assertEqual(snapshot['historical_index_only'], 350)
        plan = registry.plan(snapshot, [self.candidate(mid, ['a']) for mid in entries])
        self.assertEqual({row['action'] for row in plan['items']}, {'already_archived'})
        self.assertEqual(len(plan['items']), 377)

    def test_child_only_candidate_is_captured_and_routed(self):
        registry = Registry.load(self.registry_path)
        result = registry.plan(registry.snapshot('leaf'), [self.candidate('<only-child@example.invalid>', ['leaf'])])
        item = result['items'][0]
        self.assertEqual(item['action'], 'capture')
        self.assertEqual(item['capture_target_id'], 'root')
        self.assertEqual(item['destination_target_id'], 'leaf')
        self.assertEqual(result['execution_status'], 'planning_only')

    def test_ambiguity_no_match_and_ancestor_chain(self):
        # spectra-scenario: archive-mail-tree-scope / Two sibling targets select the same message
        registry = Registry.load(self.registry_path)
        result = registry.plan(registry.snapshot('root'), [
            self.candidate('<one@example.invalid>', ['a', 'b']),
            self.candidate('<two@example.invalid>', []),
            self.candidate('<three@example.invalid>', ['root', 'a', 'leaf'])])['items']
        self.assertEqual([(r['destination_target_id'], r['reason']) for r in result],
                         [('root', 'ambiguous_intake'), ('root', 'unclassified_intake'), ('leaf', 'confirmed_match')])

    def test_multiple_historical_locations_are_not_collapsed_to_fake_owner(self):
        entry = {'<m@example.invalid>': {'file': 'm.md'}}
        self.index('a', entry)
        self.index('root', entry)
        snap = Registry.load(self.registry_path).snapshot('a')
        self.assertEqual(snap['unique_message_ids'], 1)
        self.assertEqual({r['target_id'] for r in snap['history']['<m@example.invalid>']}, {'a', 'root'})

    def test_missing_and_corrupt_scope_index_refuse_partial_snapshot(self):
        path = self.base / 'b/index.json'
        path.unlink()
        with self.assertRaises(RegistryError): Registry.load(self.registry_path).snapshot('a')
        path.write_text('{broken')
        with self.assertRaises(RegistryError): Registry.load(self.registry_path).snapshot('a')
        path.write_text('{"version":"1.0","emails":[]}')
        with self.assertRaises(RegistryError): Registry.load(self.registry_path).snapshot('a')

    def test_unrelated_missing_path_reported_but_not_part_of_selected_snapshot(self):
        (self.base / 'other/index.json').unlink()
        registry = Registry.load(self.registry_path)
        self.assertEqual(registry.snapshot('a')['unique_message_ids'], 0)
        other = next(t for t in registry.inventory() if t['id'] == 'other')
        self.assertTrue(other['errors'])

    def test_invalid_schema_cycles_parent_and_ids(self):
        for mutate in [
            lambda d: d.update(version=True),
            lambda d: d.update(extra=1),
            lambda d: d['targets'][0].update(parent_id='leaf'),
            lambda d: d['targets'][0].update(parent_id='missing'),
            lambda d: d['targets'][1].update(id='root'),
            lambda d: d['targets'][0].update(output_dir='relative'),
            lambda d: d['targets'][0].update(own_addresses=[]),
        ]:
            with self.subTest(mutate=mutate):
                d = copy.deepcopy(self.data)
                mutate(d)
                with self.assertRaises(RegistryError): Registry(d)

    def test_symlink_alias_to_shared_index_is_rejected(self):
        alias = self.base / 'index-alias.json'
        alias.symlink_to(self.base / 'root/index.json')
        self.data['targets'][1]['index_file'] = str(alias)
        with self.assertRaises(RegistryError): Registry(self.data)

    def test_hard_link_and_cross_role_shared_files_are_rejected(self):
        import os
        path = self.base / 'a/index.json'
        path.unlink()
        os.link(self.base / 'root/index.json', path)
        with self.assertRaises(RegistryError): Registry(self.data)
        path.unlink()
        path.write_text('{"version":"1.0","emails":{}}')
        self.data['targets'][1]['config_file'] = str(self.base / 'root/index.json')
        with self.assertRaises(RegistryError): Registry(self.data)

    def test_case_alias_to_same_existing_file_is_rejected(self):
        alias = self.base / 'root/INDEX.JSON'
        if not alias.is_file():
            self.skipTest('case-sensitive filesystem has distinct names')
        self.data['targets'][1]['index_file'] = str(alias)
        with self.assertRaises(RegistryError): Registry(self.data)

    def test_duplicate_json_keys_fail_loudly(self):
        self.registry_path.write_text('{"version":1,"version":1,"targets":[]}')
        with self.assertRaises(RegistryError): Registry.load(self.registry_path)
        self.save_registry()
        (self.base / 'a/index.json').write_text('{"version":"1.0","emails":{"<a@b>":{},"<a@b>":{}}}')
        with self.assertRaises(RegistryError): Registry.load(self.registry_path).snapshot('a')

    def test_escaping_index_paths_and_bad_message_ids_rejected(self):
        for entries in [
            {'<a@b>': {'file': '../outside.md'}},
            {'<a@b>': {'file': '/outside.md'}},
            {'not-a-message-id': {'file': 'a.md'}},
            {'<a@b>': []},
        ]:
            self.index('a', entries)
            with self.assertRaises(RegistryError): Registry.load(self.registry_path).snapshot('a')
        (self.base / 'a/output/escape.md').symlink_to(self.base / 'other/config.yaml')
        self.index('a', {'<a@b>': {'file': 'escape.md'}})
        with self.assertRaises(RegistryError): Registry.load(self.registry_path).snapshot('a')

    def test_candidate_outside_tree_duplicates_and_wrong_types_rejected(self):
        registry = Registry.load(self.registry_path)
        snapshot = registry.snapshot('root')
        for rows in [[self.candidate('<a@b>', ['other'])], [self.candidate('<a@b>', [True])],
                     [self.candidate('<a@b>', ['a', 'a'])], [self.candidate('<a@b>', [])] * 2]:
            with self.assertRaises(RegistryError): registry.plan(snapshot, rows)

    def test_fingerprints_change_when_index_bytes_change(self):
        registry = Registry.load(self.registry_path)
        before = registry.snapshot('a')['index_sha256']
        self.index('a', {'<a@b>': {'file': 'a.md'}})
        self.assertNotEqual(before, registry.snapshot('a')['index_sha256'])

    def test_shared_index_directory_is_rejected(self):
        path=self.base/'root/second-index.json'
        path.write_text('{"version":"1.0","emails":{}}')
        self.data['targets'][1]['index_file']=str(path)
        with self.assertRaisesRegex(RegistryError,'index directories'):
            Registry(self.data)

    # --- #884: an unreadable target is left out together with its mail ---------------------------------------
    def broken(self, tid, text='{'):
        (self.base / tid / 'index.json').write_text(text)

    def test_strict_snapshot_is_unchanged_and_names_no_skipped_target(self):
        registry = Registry.load(self.registry_path)
        self.assertEqual(registry.snapshot('leaf')['skipped_targets'], [])
        self.broken('a')
        with self.assertRaises(RegistryError):
            registry.snapshot('leaf')

    def test_skip_leaves_out_only_the_unreadable_target_and_its_partial_history(self):
        cases = {
            'not json': lambda: self.broken('a'),
            'wrong shape': lambda: self.broken('a', '{"version":"1.0","emails":[]}'),
            'missing index': lambda: (self.base / 'a/index.json').unlink(),
            'missing output': lambda: (self.base / 'a/output').rmdir(),
            # the first entry is fine, the second is not: none of the history of `a` counts
            'one bad entry': lambda: self.index('a', {'<ok@example.invalid>': {'file': 'ok.md'},
                                                      '<bad@example.invalid>': {'file': '../elsewhere/bad.md'}}),
        }
        for name, damage in cases.items():
            with self.subTest(name):
                self.tearDown(); self.doCleanups(); self.setUp()
                self.index('b', {'<b@example.invalid>': {'file': 'b.md'}})
                registry = Registry.load(self.registry_path)
                damage()
                snapshot = registry.snapshot('leaf', skip_unreadable=True)
                self.assertEqual([row['target_id'] for row in snapshot['skipped_targets']], ['a'])
                self.assertTrue(snapshot['skipped_targets'][0]['reason'].strip())
                self.assertEqual(snapshot['target_ids'], ['b', 'leaf', 'root'])
                self.assertEqual(set(snapshot['index_sha256']), {'b', 'leaf', 'root'})
                self.assertEqual(set(snapshot['history']), {'<b@example.invalid>'})

    def test_root_and_configuration_files_are_never_skipped(self):
        # spectra-scenario: archive-mail-tree-scope / The root or a configuration file is unreadable
        registry = Registry.load(self.registry_path)
        (self.base / 'a/config.yaml').unlink()
        with self.assertRaisesRegex(RegistryError, 'config_file'):
            registry.snapshot('root', skip_unreadable=True)
        (self.base / 'a/config.yaml').write_text('filters: []\n')
        self.broken('root')
        with self.assertRaises(RegistryError):
            registry.snapshot('root', skip_unreadable=True)

    def test_mail_of_a_skipped_target_is_withheld(self):
        # spectra-scenario: archive-mail-tree-scope / A broken child index
        # spectra-scenario: archive-mail-tree-scope / A broken child index / planned actions with target A skipped
        self.data['targets'].append({**self.data['targets'][3], 'id': 'leaf2'})
        directory = self.base / 'leaf2'
        directory.mkdir(); (directory / 'output').mkdir()
        (directory / 'config.yaml').write_text('filters: []\n')
        self.index('leaf2', {})
        self.data['targets'][-1].update(workspace=str(directory), config_file=str(directory / 'config.yaml'),
                                        output_dir=str(directory / 'output'), index_file=str(directory / 'index.json'))
        self.save_registry()
        self.index('b', {'<known@example.invalid>': {'file': 'known.md'}})
        self.broken('a')
        registry = Registry.load(self.registry_path)
        plan = registry.plan(registry.snapshot('root', skip_unreadable=True), [
            self.candidate('<one@example.invalid>', ['a']), self.candidate('<two@example.invalid>', ['a', 'b']),
            self.candidate('<three@example.invalid>', ['b']), self.candidate('<known@example.invalid>', ['a']),
            self.candidate('<common@example.invalid>', ['leaf', 'leaf2']), self.candidate('<leaf@example.invalid>', ['leaf']),
            self.candidate('<none@example.invalid>', [])])
        self.assertEqual([row['action'] for row in plan['items']],
                         ['withheld', 'withheld', 'capture', 'already_archived', 'withheld', 'capture', 'capture'])
        for row in plan['items']:
            if row['action'] == 'withheld':
                self.assertEqual(row, {'message_id': row['message_id'], 'action': 'withheld', 'skipped_target_ids': ['a']})
        self.assertEqual(plan['items'][5]['destination_target_id'], 'leaf')
        self.assertEqual([row['target_id'] for row in plan['skipped_targets']], ['a'])

    def test_cli_skip_unreadable_flag(self):
        self.broken('a')
        candidates = self.base / 'candidates.json'
        candidates.write_text(json.dumps([self.candidate('<one@example.invalid>', ['a'])]))
        for extra in [['snapshot', '--target', 'root'], ['plan', '--target', 'root', '--candidates', str(candidates)]]:
            command = [sys.executable, str(SCRIPT), '--registry', str(self.registry_path), *extra]
            self.assertEqual(subprocess.run(command, capture_output=True).returncode, 2)
            result = subprocess.run(command + ['--skip-unreadable'], capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(json.loads(result.stdout)['skipped_targets'][0]['target_id'], 'a')

    def test_cli_match_missing_unregistered_registered_and_corrupt(self):
        command=[sys.executable,str(SCRIPT),'--registry',str(self.registry_path),'match',
                 '--workspace',str(self.base/'root'),'--output-dir',str(self.base/'root/output')]
        result=subprocess.run(command,capture_output=True,text=True)
        self.assertEqual(result.returncode,0,result.stderr)
        self.assertEqual(json.loads(result.stdout)['target_id'],'root')
        self.registry_path.unlink()
        result=subprocess.run(command,capture_output=True,text=True)
        self.assertEqual(json.loads(result.stdout)['reason'],'registry_absent')
        self.registry_path.write_text('{bad')
        result=subprocess.run(command,capture_output=True,text=True)
        self.assertNotEqual(result.returncode,0)
        self.save_registry()
        command[-1]=str(self.base/'not-registered')
        result=subprocess.run(command,capture_output=True,text=True)
        self.assertEqual(json.loads(result.stdout)['reason'],'target_unregistered')

    def test_shipped_rebuild_recipe_honors_explicit_index_directory(self):
        import os,re
        document=SCRIPT.parents[1]/'commands/archive-mail-rebuild-threads.md'
        section=document.read_text().split('### Step 2:',1)[1].split('### Step 3:',1)[0]
        code=re.search(r'```bash\n(.*?)\n```',section,re.S)[1]
        custom=self.base/'custom-state'
        env=dict(os.environ,INDEX_DIR_OVERRIDE=str(custom),archive_dir=str(self.base/'root/output'))
        code+='\nexport THREADS_FILE\npython3 -c \'import os; print(os.environ["THREADS_FILE"])\''
        run=subprocess.run(['bash','-c',code],cwd=self.base,env=env,capture_output=True,text=True,check=True)
        self.assertEqual(run.stdout.strip(),str(custom/'threads.json'))
        self.assertTrue(custom.is_dir())
        self.assertFalse((self.base/'.claude').exists())

    # --- #884: the command files state the scope rules the scripts rely on ----------------------------------
    @staticmethod
    def section(name, start, end):
        text = (SCRIPT.parents[1] / 'commands' / name).read_text(encoding='utf-8')
        return text.split(start, 1)[1].split(end, 1)[0]

    def test_zero_arguments_cover_the_tree_and_a_filter_does_not(self):
        # spectra-scenario: archive-mail-tree-scope / Zero arguments in a child target
        # spectra-scenario: archive-mail-tree-scope / An explicit filter
        entry = self.section('archive-mail.md', '### Step 1.3:', '### Step 1.4:')
        self.assertRegex(entry, r'`POSITIONAL` 為空[^\n]*整棵登錄樹[^\n]*不另外詢問')
        self.assertRegex(entry, r'`POSITIONAL` 有 filter[^\n]*保留[^\n]*不搜尋其他目標的 config')
        self.assertIn('--no-confirm', entry)
        self.assertRegex(entry, r'registry_absent[^\n]*distributed_archives[^\n]*/archive-mail-registry')
        scope = self.section('archive-mail-tree.md', '## 1. ', '## 2. ')
        self.assertIn('--skip-unreadable', scope)
        self.assertRegex(scope, r'零參數[^\n]*各目標依自己 config[^\n]*不另外詢問')

    def test_ownership_is_decided_by_each_configuration_not_by_the_date_bound(self):
        # spectra-scenario: archive-mail-tree-scope / One target excludes what another selects
        # spectra-scenario: archive-mail-tree-scope / Mail older than the date bound of its owner
        rule = self.section('archive-mail-tree.md', '## 2. ', '## 3. ')
        for phrase in ['`filters`', '`subject_keywords`', '`subject_excludes`', '`last_archived` 只決定搜尋範圍',
                       '同名 collaborator', 'withheld', '共同祖先 intake']:
            self.assertIn(phrase, rule)

    def test_one_preview_and_a_report_for_each_target(self):
        # spectra-scenario: archive-mail-tree-scope / Seven messages for three targets
        rule = self.section('archive-mail-tree.md', '## 2. ', '## 3. ')
        self.assertRegex(rule, r'整棵樹只預覽一次[^\n]*門檻')
        report = self.section('archive-mail-tree.md', '## 5. ', '\x00')
        for phrase in ['逐一列出每個目標', '被略過的目標', '扣住']:
            self.assertIn(phrase, report)

    def test_the_old_scope_rule_is_gone(self):
        plugin = SCRIPT.parents[1]
        for name in ['commands/archive-mail.md', 'commands/archive-mail-tree.md', 'commands/archive-mail-registry.md',
                     'README.md', 'CLAUDE.md']:
            text = (plugin / name).read_text(encoding='utf-8')
            for old in ['默默擴張成整棵樹', '需要擴大 corpus 時先顯示範圍', '已登錄則保留本次 filter 範圍',
                        '辨識已登錄目標並保留原 filter 限制', 'filter 命中不是自動歸屬證據']:
                self.assertNotIn(old, text, name)

    def test_cli_reads_only_and_reports_json_errors(self):
        before = {str(p): p.read_bytes() for p in self.base.rglob('*') if p.is_file()}
        command = [sys.executable, str(SCRIPT), '--registry', str(self.registry_path)]
        success = subprocess.run(command + ['snapshot', '--target', 'a'], capture_output=True, text=True)
        self.assertEqual(success.returncode, 0, success.stderr)
        self.assertEqual(json.loads(success.stdout)['root_id'], 'root')
        error = subprocess.run(command + ['snapshot', '--target', 'unknown'], capture_output=True, text=True)
        self.assertEqual(error.returncode, 2)
        self.assertIn('error', json.loads(error.stderr))
        after = {str(p): p.read_bytes() for p in self.base.rglob('*') if p.is_file()}
        self.assertEqual(before, after)


if __name__ == '__main__':
    unittest.main()
