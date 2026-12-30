#!/usr/bin/env python3
"""The scope rules in the command files of the archive tree (#884). The helpers they call are Swift; their tests are in
Tests/ArchiveTreeTests."""
import os
from pathlib import Path
import re
import subprocess
import tempfile
import unittest

PLUGIN = Path(__file__).resolve().parents[1]


class ArchiveMailTreeTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.base = Path(self.tmp.name)

    def test_shipped_rebuild_recipe_honors_explicit_index_directory(self):
        document=PLUGIN/'commands/archive-mail-rebuild-threads.md'
        section=document.read_text(encoding='utf-8').split('### Step 2:',1)[1].split('### Step 3:',1)[0]
        code=re.search(r'```bash\n(.*?)\n```',section,re.S)[1]
        custom=self.base/'custom-state'
        env=dict(os.environ,INDEX_DIR_OVERRIDE=str(custom),archive_dir=str(self.base/'root/output'))
        code+='\nexport THREADS_FILE\npython3 -c \'import os; print(os.environ["THREADS_FILE"])\''
        run=subprocess.run(['bash','-c',code],cwd=self.base,env=env,capture_output=True,text=True,check=True)
        self.assertEqual(run.stdout.strip(),str(custom/'threads.json'))
        self.assertTrue(custom.is_dir())
        self.assertFalse((self.base/'.claude').exists())

    # --- #884: the command files state the scope rules the scripts rely on ----------------------------------
    # What the command files ship as code is executed. The rest is text for an agent, and those tests only read it: they
    # hold whole sentences, the condition included, and every sentence that uses the same word, so that neither a rule
    # turned around nor a second sentence that contradicts it stays green. They do not show what an agent does.
    ENTRY, TREE, REGISTRY = 'commands/archive-mail.md', 'commands/archive-mail-tree.md', 'commands/archive-mail-registry.md'

    @staticmethod
    def plain(text):
        """Letters, digits and `[]`: neither a line break nor another punctuation mark changes a rule."""
        return ''.join(c for c in text.replace('[]', 'emptylist') if c.isalnum())

    @staticmethod
    def section(name, start, end='\x00'):
        text = (PLUGIN / name).read_text(encoding='utf-8')
        if start not in text:
            raise AssertionError(f'{name}: {start!r} is missing')
        return text.split(start, 1)[1].split(end, 1)[0]

    def whole(self):
        """The rules of a run over the tree, without those of a run with a filter."""
        return self.section(self.TREE, '### 整棵樹的執行', '### 預覽的內容')

    def assert_clauses(self, text, clauses):
        for clause in clauses:
            with self.subTest(clause=clause):
                self.assertIn(self.plain(clause), self.plain(text))

    def assert_sentences(self, text, word, expected):
        """The sentences, list items and paragraphs of `text` that contain `word` are exactly the expected ones."""
        parts = re.split(r'。|\n\s*- |\n\n', re.sub(r'```.*?```', '\n\n', text, flags=re.S))
        with self.subTest(word=word):
            self.assertEqual([self.plain(part) for part in parts if self.plain(word) in self.plain(part)],
                             [self.plain(part) for part in expected])

    def enter(self, config, *arguments, registered=True):
        """Steps 1 and 1.3 as archive-mail.md ships them, for one answer of the helper: (exit code, output)."""
        (self.base / 'config.yaml').write_text(config)
        blocks = [self.section(self.ENTRY, start).split('```bash\n', 1)[1].split('\n```', 1)[0]
                  for start in ('#### Config parsing', '#### Zero-arg 模式', '`registered: false` 時')]
        script = '\n'.join(['POSITIONAL=("$@")', *(blocks[:2] if registered else blocks), 'echo went on'])
        run = subprocess.run(['bash', '-c', script.replace('\\$', '$'), 'bash', *arguments], cwd=self.base, capture_output=True,
                             text=True, timeout=20, env={**os.environ, 'CONFIG_FILE': 'config.yaml', 'MATCH_REASON': '' if registered else 'registry_absent'})
        return run.returncode, run.stdout + run.stderr

    def test_a_target_without_filters_does_not_stop_the_run(self):
        # spectra-scenario: archive-mail-tree-scope / A target without selecting fields
        self.assertEqual(self.enter('output_dir: output\n'), (0, 'went on\n'))
        code, output = self.enter('output_dir: output\n', registered=False)
        self.assertEqual(code, 1)
        self.assertIn('沒設定 filters', output)
        self.assert_sentences(self.section(self.TREE, '## 1. ', '## 2. '), '都沒有的目標', [
            '`filters` 與 `subject_keywords` 都沒有的目標（例如只當 intake 的根目標）不搜尋、不認領，報告的搜尋命中列 0 封並註明沒有選信條件'])

    def test_the_hint_about_a_missing_registry_is_for_runs_without_arguments(self):
        # spectra-scenario: archive-mail-tree-scope / No registry yet
        related = 'distributed_archives:\n  - ../b/output\n'
        for config, arguments, code, hint in [(related, [], 1, True), ('output_dir: output\n', [], 1, False),
                                              (related + 'filters:\n  - x@example.invalid\n', [], 0, False),
                                              (related, ['x@example.invalid'], 0, False)]:
            with self.subTest(config=config, arguments=arguments):
                result, output = self.enter(config, *arguments, registered=False)
                self.assertEqual((result, '/archive-mail-registry' in output), (code, hint), output)
        # a run that goes on says it in the report
        entry = self.section(self.ENTRY, '### Step 1.3:', '### Step 1.4:')
        self.assert_sentences(entry, 'registry_absent', [
            '零參數執行遇到 `reason: registry_absent`，而 config 設了 `distributed_archives` 時，在 Step 7 報告加一行（在上面就停止的執行改由那一段印出）：'
            '這個工作區有相關的歸檔目標，但還沒有登錄表，所以這次只收了本目標；用 `/archive-mail-registry` 建立登錄表之後，零參數就會一併收',
            self.OLD_BINARY])
        self.assert_clauses(entry, ['帶 filter 的執行不加這一行：它本來就只收那個 filter'])
        self.assertIn('registry_absent', self.section(self.ENTRY, '### Step 7:', '### Step 8:'))

    def test_zero_arguments_cover_the_tree_and_a_filter_does_not(self):
        # spectra-scenario: archive-mail-tree-scope / Zero arguments in a child target
        # spectra-scenario: archive-mail-tree-scope / An explicit filter
        entry = self.section(self.ENTRY, '### Step 1.3:', '### Step 1.4:')
        self.assert_sentences(entry, 'POSITIONAL', [
            '`POSITIONAL` 為空（零參數，含只給 `--no-confirm`）：範圍是整棵登錄樹，從根目標開始，每個目標用自己的 config；不另外詢問要不要擴大範圍',
            '`POSITIONAL` 有 filter：保留這個 filter 的範圍，不搜尋其他目標的 config'])
        self.assert_sentences(entry, 'NO_CONFIRM', ['`NO_CONFIRM` 照常適用，涵蓋整棵樹的那一次預覽',
                                                    '寫進別的目標之前一律先問，`NO_CONFIRM` 不涵蓋（`archive-mail-tree.md` 第 2 節）'])
        self.assert_clauses(entry, ['確認 helper 回答的 `config_file`（解析過連結的路徑）與本次選取的 config 是同一個檔'])
        scope = self.section(self.TREE, '## 1. ', '## 2. ')
        self.assert_sentences(scope, '本命令', [
            '本命令未另限 filter，或從零參數 `/archive-mail` 轉入：範圍是整棵樹，各目標依自己 config 的 `filters` 與 `subject_keywords` 搜尋，'
            '因為父層 filter 不保證包含子層；不另外詢問要不要擴大範圍',
            '本命令另限了 filter，或從 `/archive-mail <filter> <output>` 轉入：**保留原本已授權的 filter／範圍**，不搜尋其他目標的 config'])
        self.assert_sentences(scope, '擴大 corpus', ['需要擴大 corpus 時先顯示範圍並取得使用者同意'])

    def test_unreadable_targets_are_left_out_only_by_a_run_over_the_tree(self):
        # spectra-scenario: archive-mail-tree-scope / An unreadable target in a run with a filter
        scope = self.section(self.TREE, '## 1. ', '## 2. ')
        self.assert_sentences(scope, '旗標', ['帶 filter 的執行：不帶這個旗標，缺少／損壞 index 即停止，不以空歷史繼續'])
        self.assert_sentences(scope, '--skip-unreadable', ['整棵樹的執行：snapshot 與 plan 都帶 `--skip-unreadable`'])
        self.assert_sentences(scope, '被略過的目標', [
            '被略過的目標**不搜尋、不寫入**；它的 config 只用來判斷別的目標搜到的信是不是它的（第 2 節），所以扣住的封數是下限，只有它自己搜得到的信不在內',
            '被略過的目標的 output_dir：它的 Markdown 用來認領（第 2 節），先去重就不會扣住',
            '被略過的目標讀不到 index，只用程式算它認領哪些信：`index_file` 填 `WORK_DIR` 裡一個不存在的檔名，`output_dir` 填 `WORK_DIR`，不核對 `counts.index_entries`'])
        self.assert_sentences(scope, 'config 檔', [
            '根目標讀不到，或任何目標的 config 檔讀不到時，指令會失敗，就停止',
            'config 檔讀得到而 YAML 解析不了時指令不會發現，由你停止並指出是哪一個目標：不知道它的 filters，就分不出哪些信是它的'])
        self.assert_sentences(self.section(self.TREE, '## 階段清單', '## 1. '), 'validate', [
            '`validate` 不是整棵樹執行的關卡：只要有一個目標讀不到它就失敗，而整棵樹的執行會略過那個目標'])

    def test_a_damaged_thread_index_stops_the_run_unless_its_target_is_skipped(self):
        # spectra-scenario: archive-mail-tree-scope / A damaged thread index
        self.assert_sentences(self.section(self.TREE, '## 1. ', '## 2. '), 'skipped_targets', [
            '讀不到的非根目標列在 `skipped_targets`，其他目標照收',
            '整棵樹的執行也一樣停止，並在那一行後面寫出是哪一個目標的 `threads.json`；`skipped_targets` 裡的目標不跑 Step 1.5，所以不會因為它的 `threads.json` 停止'])

    def test_known_mail_of_any_target_is_no_candidate_of_the_whole_run(self):
        # spectra-scenario: archive-mail-tree-scope / Mail that is already in a folder but not in its index
        # spectra-scenario: archive-mail-tree-scope / A Markdown attachment in the folder of a target
        scope = self.section(self.TREE, '## 1. ', '## 2. ')
        self.assert_sentences(scope, 'Step 2.1', [
            '樹外目錄沿用原 Step 2.1 的只讀額外 dedup，缺目錄仍警告', '來源有兩種，深度都同 Step 2.1，這些信不是候選，報告列出它在哪裡：',
            '每個目標（含被略過的）原本的 Step 2.1 來源：樹外的 `distributed_archives` 與 output_dir 底下的 symlink 目錄',
            '1. 在該目標的 workspace 執行 archive-mail.md Step 2.1 的區塊'])
        self.assert_sentences(scope, '聯集', [
            'date-only 策略不能取代已知 ID 歷史：帶 filter 的執行仍可拿它作額外篩選；整棵樹的執行裡 `last_archived` 只限制該目標自己的搜尋，不拿來篩掉聯集裡的信',
            '整棵樹的執行把所有目標的額外去重來源合成一份，套用到所有目標搜尋結果的聯集，不論是哪個目標搜到、也不論本地的 `dedup_strategy`'])
        self.assert_sentences(scope, 'frontmatter', ['只算第一行就是 `---`（frontmatter 開頭）的檔案'])
        self.assert_clauses(scope, [
            '兩種來源都不讀下面三種資料夾。看的是檔案實際在哪裡（連結先解析），不論掃到它的是哪個目標、經過哪個連結：- `archive-stage-*`：沒清掉的暫存檔'
            '不能證明信已經歸檔。- 任何目標的附件資料夾（該目標有效的 `data_dir`、`{documents_dir}/{email_md_stem}/` 與登錄的 `attachment_roots`；設定成 output_dir '
            '本身的不排除）：附件不能證明信已經歸檔。- 被略過的目標的 output_dir：它的 Markdown 用來認領（第 2 節），先去重就不會扣住。'])
        self.assert_clauses(scope, ['每個讀得到的目標 output_dir 裡 Markdown 的 `message_id`：index 沒有記到、但檔案已經在的信'])

    def test_ownership_is_decided_by_each_configuration_not_by_the_date_bound(self):
        # spectra-scenario: archive-mail-tree-scope / Mail older than the date bound of its owner
        # spectra-scenario: archive-mail-tree-scope / The user names a destination
        # spectra-scenario: archive-mail-tree-scope / Mail that every finder excludes
        whole = self.whole()
        for word, expected in {
            '判定': ['用**每個**目標自己的 config，對各目標搜尋結果的聯集判定', '`skipped_targets` 裡的目標也要參與判定；它的 output_dir 讀得到時，'
                   'Markdown frontmatter 的 `message_id`（唯讀，哪些檔案算、讀多深，同第 1 節第 5 項）也算它認領'],
            'Step 3': ['先選信：T 的 `filters` 或 `subject_keywords` 依 `archive-mail.md` Step 3 的規則選中的信（含 `exclude_mailboxes` 與 thread 擴展）'],
            'refinement': [
                '再對選出的這批信跑一次 T 的 Step 4.0 refinement，不是對整個聯集跑，也不是一封一封跑：refinement 整串留或丟，給它的信不同，結果就不同',
                '這個聯集是去重**之前**的，已歸檔的信也在裡面，順序同 `archive-mail.md` 的 Step 4.0 與 4.1：先 refinement，再依第 1 節第 4、5 項把已歸檔的信從候選拿掉',
                '`last_archived` 只決定搜尋範圍，不是歸屬判準：比 T 的界線舊、由別的目標搜到的信，跟其他信一樣參加 T 的選信與 refinement',
                '搜到它的目標都用 refinement 排除它，又沒有別的目標認領：這封信**不是候選**，不寫進 candidates，只出現在 refinement 摘要行（各目標的 `refinement_lines`）'],
            'subject_excludes': ['被 T 的 `subject_excludes` 擋下的信，T 不認領；另一個目標選中它就由那個目標認領'],
            'last_archived': ['`last_archived` 只決定搜尋範圍，不是歸屬判準：比 T 的界線舊、由別的目標搜到的信，跟其他信一樣參加 T 的選信與 refinement'],
            '留下來的信': ['留下來的信由 T 認領'],
            '不算認領': ['同名 collaborator 不算認領，只看 config 判準'],
            'matched_target_ids': [
                '`matched_target_ids` 放所有認領這封信的目標',
                '使用者在預覽裡明確指定的目的地，取代這封信其他的認領：`matched_target_ids` 改成只放指定的那個目標，再重跑 plan',
                '被略過的目標也認領這封信時，把它一起留在 `matched_target_ids`，信仍然扣住'],
            '[]': ['整棵樹的執行不寫 `[]`：那等於把使用者設定的排除反過來，帶 `--skip-unreadable` 的 plan 也會拒絕'],
            'withheld': ['planner 會把這些信標成 `withheld`，不寫進任何目標'],
            '共同祖先': ['兩個互不為祖先的目標都認領時，planner 留在共同祖先 intake'],
        }.items():
            self.assert_sentences(whole, word, expected)
        # the other place that says what goes into the candidates
        self.assert_sentences(self.section(self.REGISTRY, '候選 JSON 格式', '### 讀不到的原因'), '整棵樹', [
            '`matched_target_ids` 依 `archive-mail-tree.md` 第 2 節填：整棵樹的執行由每個目標自己的 config 決定，沒有目標認領的信不寫進這份 JSON；'
            '帶 filter 的執行只放已確認分類判準命中的目標，沒把握用空陣列，不猜一個下層'])

    def test_refinement_sees_the_mail_that_is_archived_already(self):
        # spectra-scenario: archive-mail-tree-scope / A thread that refinement drops as a whole
        self.assert_sentences(self.whole(), '去重', [
            '這個聯集是去重**之前**的，已歸檔的信也在裡面，順序同 `archive-mail.md` 的 Step 4.0 與 4.1：先 refinement，再依第 1 節第 4、5 項把已歸檔的信從候選拿掉'])

    def test_a_run_with_a_filter_keeps_its_own_rules(self):
        # spectra-scenario: archive-mail-tree-scope / Destinations of a run with a filter
        filtered = self.section(self.TREE, '### 帶 filter 的執行', '### 整棵樹的執行')
        asks = ('只要有信的目的地不是目前的目標（`/archive-mail` 所在的目標，或本命令的 `<target-id>`），寫入前就要列出這些信與目的地並詢問使用者，只有 1 封也要問；'
                '`archive-mail.md` Step 4.5 的略過條件，包含 `--no-confirm`，都不涵蓋這些目的地')
        for word, expected in {
            'matched_target_ids': ['`matched_target_ids` 只放已確認分類判準命中的目標，沒把握放 `[]`'],
            '歸屬': ['同名 collaborator 或 filter 命中不是自動歸屬證據'],
            '授權': ['先依既有 confirmation-protocol 取得這份 corpus／目的地映射的授權；先前只批准單一 workspace 的動作，不能當成額外子樹寫入授權'],
            '詢問': [asks], 'no-confirm': [asks],
        }.items():
            self.assert_sentences(filtered, word, expected)
        skip = self.section(self.ENTRY, '**Skip Phase 2+3**', '### Step 5:')
        self.assert_clauses(skip, ['上面的略過條件不涵蓋一種寫入：已登錄的目標帶 filter 時，寫進目前目標以外的目的地一律先問'])

    def test_the_intake_of_the_root_is_no_destination(self):
        # spectra-scenario: archive-mail-tree-scope / Destinations of a run with a filter
        self.assert_sentences(self.section(self.TREE, '### 帶 filter 的執行', '### 整棵樹的執行'), '中轉', [
            '根目標的中轉不算另一個目的地：信都先寫進根目標，分派之後清掉，只在它的 index 留下去重用的紀錄；預覽的 capture root 就是它'])

    def test_a_target_that_changed_during_the_search_starts_the_run_again(self):
        # spectra-scenario: archive-mail-tree-scope / A target that is repaired during the search
        self.assert_sentences(self.section(self.TREE, '## 2. ', '### 帶 filter 的執行'), '重來', [
            'plan 會重新讀取整棵樹：它的 `registry_sha256` 或 `skipped_targets` 與第 1 節 snapshot 的不同時（搜尋期間登錄表改了，或有目標修好或壞了），從第 1 節重來，因為新加入或修好的那個目標沒有搜尋過'])

    def test_the_confirmation_rules_agree_with_the_two_scopes(self):
        # spectra-scenario: archive-mail-tree-scope / Destinations of a run with a filter
        # spectra-scenario: archive-mail-tree-scope / The flag that skips the preview
        rules = self.section('rules/confirmation-triggers.md', '# Confirmation Triggers')
        for word, expected in {
            '884': ['一次操作會寫進多個 workspace 時（整棵登錄樹的歸檔，#884），每個會被寫入的目標都要有使用者採用的這個設定才算，一個目標的設定不代表其他目標',
                    '例外，只有 1 封也要問：帶 filter 的歸檔要寫進目前目標以外的已登錄目標（#884）'],
            '這一種': ['`--no-confirm` 不涵蓋這一種'],
            'archive-mail-tree': ['`/archive-mail` 的 `--no-confirm`（其他 command 沒有解析這個旗標，打了不算授權，包含 `/archive-mail-tree`；'
                                  '從零參數 `/archive-mail` 轉入整棵樹的執行時照樣有效，涵蓋那一次預覽）'],
        }.items():
            self.assert_sentences(rules, word, expected)
        self.assertIn('影響 emails 數 ≥ 5，或帶 filter 的歸檔要寫進別的已登錄目標?', rules)

    def test_one_preview_and_a_report_for_each_target(self):
        # spectra-scenario: archive-mail-tree-scope / Seven messages for three targets
        # spectra-scenario: archive-mail-tree-scope / One small target skips confirmation
        # spectra-scenario: archive-mail-tree-scope / The flag that skips the preview
        self.assert_sentences(self.whole(), '預覽', [
            '使用者在預覽裡明確指定的目的地，取代這封信其他的認領：`matched_target_ids` 改成只放指定的那個目標，再重跑 plan',
            '整棵樹只預覽一次（計畫過期而重做時，新計畫另外預覽，見第 4 節），門檻與略過條件同 `archive-mail.md` Step 4.5，以全部候選合計；不替每個目標各問一次',
            '`--no-confirm` 涵蓋這一次預覽，但只有從 `/archive-mail` 轉入時才算：只有它解析這個旗標，直接對本命令打的不算授權',
            '只有其中幾個目標設了它，照常預覽',
            '預覽另外列出每個目標各收幾封、留在 intake 的信、被略過的目標（附原因）與扣住的封數'])
        self.assert_sentences(self.whole(), 'confirmation: skip', [
            '`confirmation: skip` 只有在**每個**會被寫入的目標都由使用者採用時才算；新信都先收進根目標，所以根目標一定在內'])
        self.assert_sentences(self.section(self.ENTRY, '**Skip Phase 2+3**', '### Step 5:'), '整棵登錄樹', [
            '一次收整棵登錄樹時，每個會被寫入的目標都要有它才算（#884，`archive-mail-tree.md` 第 2 節）'])

    def test_every_end_of_a_run_over_the_tree_gives_the_report(self):
        # spectra-scenario: archive-mail-tree-scope / A quiet run with a broken target
        # spectra-scenario: archive-mail-tree-scope / The skipped target is the one the user stands in
        self.assert_sentences(self.whole(), '沒有要寫入', [
            '沒有要寫入的信（沒有新信，或全部扣住）時不做 staging、不呼叫 execute，直接給第 5 節的報告'])
        report = self.section(self.TREE, '## 5. ')
        for word, expected in {
            '這份報告': ['整棵樹的執行，snapshot 成功之後不論怎麼結束都給這份報告：完成、沒有要寫入的信、使用者取消、中途停止都一樣'],
            '第一行': ['使用者所在的目標被略過時，報告與預覽的第一行先說：這個目標這次沒有收信、原因代碼的意思，修法在 `archive-mail-registry.md`〈讀不到的原因〉'],
            'no-confirm': ['`--no-confirm` 略過了預覽時，寫出 `確認略過的依據: --no-confirm(使用者叫用);略過: 整棵樹的預覽`'],
            '幾封': ['逐一列出每個目標收了幾封（0 封也列，留在 intake 的算在那個目標）；沒有選信條件的目標註明', '被略過的目標：目標、原因、扣住幾封',
                    '目標與原因取 snapshot 或 plan 的 `skipped_targets`，各扣住幾封從 plan 的 `skipped_target_ids` 算；還沒有 plan 就停止時，寫「扣住的封數還沒有計算」'],
            '還沒有 plan': ['目標與原因取 snapshot 或 plan 的 `skipped_targets`，各扣住幾封從 plan 的 `skipped_target_ids` 算；還沒有 plan 就停止時，寫「扣住的封數還沒有計算」'],
            '下限': ['有目標被略過時寫明限制：扣住的封數是下限，扣住的信裡可能有早已歸檔的；被略過的目標不搜尋，所以只因為 thread 擴展才屬於它的信認不出來，可能收進別的目標；'
                    '被略過目標的 index 解析不了、Markdown 也讀不到時，認不出它已有的信，別的目標認領的話可能再收一份'],
        }.items():
            self.assert_sentences(report, word, expected)
        self.assert_sentences(self.section(self.TREE, '## 4. ', '## 5. '), 'stale', [
            '`stale plan`（含預覽後有目標修好或又壞了一個）與 `invalid or stale capture item`（例如預覽後，被略過目標的 index 多記了其中一封信）都要重新 snapshot／plan／預覽：先說明計畫為什麼過期，再對新計畫預覽一次，前一次的確認不沿用'])

    def test_the_scope_rules_of_a_filter_stay_out_of_the_run_over_the_tree(self):
        for name in [self.ENTRY, self.TREE, self.REGISTRY, 'README.md', 'CLAUDE.md']:
            text = (PLUGIN / name).read_text(encoding='utf-8')
            for old in ['默默擴張成整棵樹', '已登錄則保留本次 filter 範圍', '辨識已登錄目標並保留原 filter 限制',
                        'missing/corrupt index 拒絕不完整快照', '未知或歧義留 intake', '未知或跨支線歧義留 intake', '驗證 registry／scope']:
                self.assertNotIn(old, text, name)
        self.assertNotIn('不是自動歸屬證據', self.whole())

    def refine(self):
        """The refinement recipe that archive-mail.md ships, as the command runs it."""
        text = (PLUGIN / self.ENTRY).read_text(encoding='utf-8')
        namespace = {'__name__': 'archive_recipe'}
        for name in ('date', 'refinement'):
            block = text.split(f'<!-- archive-mail-{name}-recipe:start -->', 1)[1].split(f'<!-- archive-mail-{name}-recipe:end -->', 1)[0]
            exec(compile(block.split('```python', 1)[1].rsplit('```', 1)[0], name, 'exec'), namespace)
        return lambda rows, config: [row['message_id'] for row in namespace['apply_refinement'](rows, config, lambda row: True)[0]]

    @staticmethod
    def row(number, subject, sender='sender@example.invalid'):
        return {'subject': subject, 'sender': sender, 'to': [], 'cc': [], 'message_id': f'<{number}@example.invalid>'}

    def test_mail_that_one_target_excludes_stays_with_the_target_that_selects_it(self):
        # spectra-scenario: archive-mail-tree-scope / One target excludes what another selects
        # Where the planner sends mail with these matches is in RegistryTests.swift.
        refine = self.refine()
        fetched = [self.row(0, 'Newsletter May'), self.row(1, 'Advert'), self.row(2, 'Report')]
        self.assertEqual(refine(fetched, {'subject_excludes': ['newsletter', 'advert']}), ['<2@example.invalid>'])
        self.assertEqual(refine(fetched, {'subject_excludes': ['advert']}), ['<0@example.invalid>', '<2@example.invalid>'])

    def test_the_refinement_answers_differently_for_another_set_of_messages(self):
        # spectra-scenario: archive-mail-tree-scope / A thread that refinement drops as a whole
        # Why the command says which messages go in: the selection of the target, all at once.
        refine = self.refine()
        config = {'sender_excludes': ['bot@example.invalid']}
        new, reply = self.row(1, 'Topic'), self.row(2, 'Re: Topic', 'bot@example.invalid')
        self.assertEqual(refine([new, reply], config), [])  # both are selected: the thread goes as a whole
        self.assertEqual(refine([new], config) + refine([reply], config), ['<1@example.invalid>'])  # one at a time: not the rule

    OLD_BINARY = ('輸出以 `MAIL_TOOL_UNAVAILABLE:` 開頭（裝的伺服器執行檔不在或太舊）時也停止，把訊息告訴使用者；'
                  '只有 `~/.claude/.mail/archives.json` 不存在時照 `registry_absent` 繼續，因為那時沒有任何目標登錄過')

    def test_an_old_binary_stops_the_run_unless_nothing_is_registered(self):
        # spectra-scenario: archive-mail-tree-scope / The installed binary is too old
        self.assert_sentences(self.section(self.ENTRY, '### Step 1.3:', '### Step 1.4:'), 'MAIL_TOOL_UNAVAILABLE', [self.OLD_BINARY])
        self.assert_sentences(self.section(self.REGISTRY, '## 只讀命令', '### 讀不到的原因'), 'MAIL_TOOL_UNAVAILABLE', [
            '輸出以 `MAIL_TOOL_UNAVAILABLE:` 開頭（結束碼 69）表示裝的執行檔不在或太舊：把訊息告訴使用者並停止，不自己讀寫登錄檔、index 或 journal 來代替'])


if __name__ == '__main__':
    unittest.main()
