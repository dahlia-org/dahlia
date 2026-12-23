import type { ToolAccess } from "../src/contract/provider";

const unchanged = '引き続き確認\n'.repeat(1200);
export const fileExample = {
  original: `# 進捗\n初稿\n${unchanged}来月`,
  revised: `# 進捗\n改訂版\n確認済み\n${unchanged}翌週\n`,
};

export async function exerciseChatFiles(
  find: (selector: string, text?: string) => Promise<HTMLElement>,
  type: (selector: string, value: string) => Promise<void>,
  waitFor: (check: () => boolean) => Promise<void>,
) {
  const click = async (selector: string, label?: string) => (await find(selector, label)).click();
  const page = '.settings-pages section[data-category="files"]:not([hidden])';
  async function open() {
    await click('button[aria-label="設定"]');
    await find('.settings-dialog[open] .settings-actions button[type=submit]:enabled');
    await click('.settings-dialog[open] .settings-pages nav button:enabled', '実行環境');
    await click('.settings-details [data-page=files]');
    await find(page);
  }
  async function close() {
    await click('.settings-dialog > .session button', '閉じる');
    await waitFor(() => !document.querySelector('.settings-dialog[open]'));
  }
  await open();
  await click(`${page} button:enabled`, 'ファイルまたはフォルダを追加');
  const readonly = await find(`${page} .chat-location select:enabled`) as HTMLSelectElement;
  readonly.value = 'write';
  readonly.dispatchEvent(new Event('change', {bubbles: true}));
  const error = await find(`${page} .chat-location [role=alert]`, 'この場所には保存できません');
  if (readonly.value !== 'read' || readonly.getAttribute('aria-describedby') !== error.id) throw new Error('Missing read-only feedback');
  await click(`${page} .location-controls button:enabled`);
  await find(`${page} .location-help`, 'ファイルへのアクセスはオフです');
  await click(`${page} .location-choose:enabled`);
  const select = await find(`${page} .chat-location select:enabled`) as HTMLSelectElement;
  if (select.value !== 'read') throw new Error('Writable without consent');
  select.value = 'write';
  select.dispatchEvent(new Event('change', {bubbles: true}));
  await waitFor(() => select.matches(':enabled') && select.value === 'write');
  await close();
  await type('.composer textarea[aria-label="質問"]', '文書の変更を試す');
  await click('.composer button.primary:enabled', '質問を送信');
  await find('.file-review bdi', '/Documents/notes.md');
  await find('.file-review pre', '初稿');
  await click('.tool-review button:enabled', '今回だけ共有');
  await find('.file-removed', '初稿');
  await find('.file-gap', '変更のない 1200 行');
  await find('.file-removed strong', '1203 行目');
  await find('.file-added strong', '1204 行目');
  await find('.file-removed small', '末尾に改行なし');
  const changes = document.querySelectorAll<HTMLElement>('.file-change');
  if (changes.length !== 2 || [...changes].some(block => block.innerText.includes('引き続き確認') || block.scrollWidth > block.clientWidth + 1)) {
    throw new Error('Long document changes not separated or clipped');
  }
  await click('.tool-review .review-size');
  await find('dialog.review-expanded[open] .file-added', '改訂版');
  await find('.file-added', '翌週');
  await click('.file-review summary', '保存する全文を確認');
  await find('.file-review details[open] pre', '引き続き確認');
  const content = await find('dialog .review-content');
  content.scrollTop = 100;
  await click('dialog .review-size');
  await find('.file-review details[open] pre', '翌週');
  if (Math.abs((await find('.tool-review .review-content')).scrollTop - 100) > 1) throw new Error('Lost file review position');
  await click('.tool-review button.danger:enabled', '上書き保存');
  await find('.file-review bdi', 'rejected.txt');
  await click('.tool-review button:enabled', '拒否');
  await find('.chat article[data-role=assistant]', '承認した編集だけを反映しました');
  await open();
  const permission = await find(`${page} .chat-location select:enabled`) as HTMLSelectElement;
  if (permission.value !== 'write') throw new Error('Missing saved file permission');
  await click(`${page} .location-controls button:enabled`);
  await find(`${page} .location-help`, 'ファイルへのアクセスはオフです');
  await close();
  await click('.thread-bar button[aria-label="新しい会話"]:enabled');
  await find('.new-chat .starter-list button');
}

export async function fileReply(tools: ToolAccess, example: typeof fileExample) {
  const file = {location: 'work', path: 'notes.md'};
  const read = JSON.parse(await tools.execute('file_read', file));
  if (read.body !== example.original || read.path || read.identity) throw new Error('Unexpected file data');
  const saved = JSON.parse(await tools.execute('file_edit', {...file, body: example.revised}));
  const refused = JSON.parse(await tools.execute('file_create', {...file, path: 'rejected.txt', body: 'do not save'}));
  if (!saved.saved || refused.approval !== 'declined') throw new Error('Wrong file decisions');
  return '承認した編集だけを反映しました';
}
