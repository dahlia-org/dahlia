import assert from 'node:assert/strict';
import { test } from 'node:test';
import { botTools, calendarTools, calendarWriteTools, listedItemIDs, listedSourceURLs, registerBotTools, registerCalendarTools, registerEventTools } from '../../Sources/Dahlia/PiExtension/event-tools.ts';

// korotovsky/slack-mcp-server Message columns; Text contains CSV quoting and an unrelated Slack URL.
const slackCSVHeader = 'MsgID,UserID,UserName,RealName,Channel,ThreadTs,Text,Time,Permalink,Reactions,BotName,FileCount,AttachmentIDs,HasMedia,Cursor';
const slackURL = 'https://team.slack.com/archives/C123/p1700000000123456';
const slackCSV = (permalink = slackURL, cursor = '') => `${slackCSVHeader}\r\n1700000000.123456,U1,alice,Alice,C123 (#general),,"Hello, ""quoted""\nhttps://team.slack.com/archives/C999/p1700000000999999",2026-11-28T00:00:00Z,${permalink},,,0,,false,${cursor}\r\n`;

test('selection tool requires a stable key and a reason, and bridges the new shape', async () => {
  const registered = [];
  const calls = [];
  registerEventTools({ on() {}, registerTool(tool) { registered.push(tool); } }, async (_ctx, name, args) => {
    calls.push({ name, args });
    return { success: true, recorded: 1, limit_reached: false };
  });
  const tool = registered[0];
  assert.deepEqual(tool.parameters.properties.items.items.required, ['key', 'note']);
  assert.deepEqual(Object.keys(tool.parameters.properties.items.items.properties).sort(), ['key', 'topic', 'note', 'ref', 'url', 'occurred_at', 'sender'].sort());
  const args = { items: [{ key: 'mail-1', topic: 'thread-1', note: 'A response is needed', ref: { messageId: 'mail-1' } }] };
  const result = await tool.execute('', args, undefined, undefined, {});
  assert.deepEqual(calls, [{ name: 'eventRecord', args }]);
  assert.equal(JSON.parse(result.content[0].text).recorded, 1);
});

test('read accounting recognizes Gmail messages and Slack messages', () => {
  assert.deepEqual(listedItemIDs([{ text: JSON.stringify({ items: [{ id: 'm1', threadId: 't1' }] }) }]), ['m1']);
  assert.deepEqual(listedItemIDs([{ text: JSON.stringify({ messages: { matches: [{ ts: '1.2' }] } }) }]), ['1.2']);
  assert.equal(botTools.bot.some(tool => tool.name === 'inbox_read'), true);
});

test('Slack CSV preserves the matching message ID and permalink across quoted multiline text', () => {
  const content = [{ text: slackCSV() }];
  assert.deepEqual(listedItemIDs(content), ['1700000000.123456']);
  assert.deepEqual(listedSourceURLs(content, 'slack'), { '1700000000.123456': slackURL, 'C123/1700000000.123456': slackURL });
  assert.deepEqual(listedSourceURLs(content, 'mail'), {});
  for (const permalink of ['', 'https://unrelated.example', 'https://team.slack.com/archives/C123/p1700000000999999']) {
    const content = [{ text: slackCSV(permalink) }];
    assert.deepEqual(listedItemIDs(content), ['1700000000.123456']);
    assert.deepEqual(listedSourceURLs(content, 'slack'), {});
  }
  for (const text of [`${slackCSVHeader}\n"unterminated`, `${slackCSVHeader}\nmissing,columns`, 'Text,URL\ntext,https://unrelated.example']) {
    assert.deepEqual(listedItemIDs([{ text }]), []);
    assert.deepEqual(listedSourceURLs([{ text }], 'slack'), {});
  }
});

test('Slack CSV observations keep IDs, source links and last-row continuation metadata together', async () => {
  let observe;
  const calls = [];
  registerEventTools({ on(_name, handler) { observe = handler; }, registerTool() {} }, async (_ctx, name, args) => calls.push({ name, args }), 'slack');
  const first = { toolName: 'mcp__slack__conversations_search_messages', input: { query: 'new messages', count: 10 }, content: [{ text: slackCSV(slackURL, 'c2') }] };
  await observe(first, {});
  const page = calls[0].args;
  assert.deepEqual(page.ids, ['1700000000.123456']);
  assert.deepEqual(page.links, { '1700000000.123456': slackURL, 'C123/1700000000.123456': slackURL });
  assert.deepEqual(JSON.parse(page.pages[0].nextRequestKey), [first.toolName, { count: 10, cursor: 'c2', query: 'new messages' }]);
  assert.equal(page.pages[0].hasMore, true);
  await observe({ ...first, input: { ...first.input, cursor: 'c2' }, content: [{ text: `${slackCSVHeader}\r\n` }] }, {});
  assert.deepEqual(calls[1].args.ids, []);
  assert.equal(calls[1].args.links, undefined);
  assert.deepEqual(calls[1].args.pages, [{ requestKey: page.pages[0].nextRequestKey, nextRequestKey: '', root: false, hasMore: false }]);
});

test('Slack CSV history and replies complete cursor chains when limit is omitted or cleared', async () => {
  for (const name of ['conversations_history', 'conversations_replies']) {
    for (const limit of ['50', '1d']) {
      let observe;
      const pages = [];
      registerEventTools({ on(_name, handler) { observe = handler; }, registerTool() {} }, async (_ctx, _name, args) => pages.push(...args.pages), 'slack');
      const toolName = `mcp__custom_slack__${name}`;
      const scope = { channel_id: 'C123', include_activity_messages: false, ...(name === 'conversations_replies' ? { thread_ts: '1700000000.123456' } : {}) };
      const root = { ...scope, limit };
      await observe({ toolName, input: root, content: [{ text: slackCSV(slackURL, 'c2') }] }, {});
      await observe({ toolName, input: { ...scope, cursor: 'c2' }, content: [{ text: slackCSV(slackURL, 'c3') }] }, {});
      await observe({ toolName, input: { ...scope, cursor: 'c3', limit: '' }, content: [{ text: `${slackCSVHeader}\r\n` }] }, {});
      assert.equal(pages[0].root, true);
      assert.deepEqual(JSON.parse(pages[0].requestKey)[1], root);
      assert.equal(pages[0].nextRequestKey, pages[1].requestKey);
      assert.equal(pages[1].nextRequestKey, pages[2].requestKey);
      assert.equal(pages[2].nextRequestKey, '');
      assert.equal(pages[2].hasMore, false);
      assert.deepEqual(pages.slice(1).map(page => page.root), [false, false]);
      // The normalized continuation still retains every content-shaping argument.
      for (const change of [{ channel_id: 'C999' }, { include_activity_messages: true }, { limit: '100' },
        ...(scope.thread_ts ? [{ thread_ts: '1700000000.999999' }] : [])]) {
        await observe({ toolName, input: { ...scope, cursor: 'c2', ...change }, content: [{ text: `${slackCSVHeader}\r\n` }] }, {});
        assert.notEqual(pages[0].nextRequestKey, pages.at(-1).requestKey);
      }
    }
  }
});

test('Slack cursor limit clearing does not weaken search, JSON or other tool request identities', async () => {
  for (const [toolName, text] of [
    ['mcp__slack__conversations_search_messages', slackCSV(slackURL, 'c2')],
    ['mcp__other__history', slackCSV(slackURL, 'c2')],
    ['mcp__slack__conversations_history', JSON.stringify({ messages: [], nextCursor: 'c2', has_more: true })],
  ]) {
    let observe;
    const pages = [];
    registerEventTools({ on(_name, handler) { observe = handler; }, registerTool() {} }, async (_ctx, _name, args) => pages.push(...args.pages), 'slack');
    const root = { query: 'new messages', count: 10, limit: '50', filter: { channel: 'C123' } };
    await observe({ toolName, input: root, content: [{ text }] }, {});
    assert.deepEqual(JSON.parse(pages[0].nextRequestKey), [toolName, { ...root, cursor: 'c2' }]);
    for (const change of [{ limit: '' }, { count: 100 }, { query: 'other' }, { filter: { channel: 'C999' } }]) {
      await observe({ toolName, input: { ...root, cursor: 'c2', ...change }, content: [{ text }] }, {});
      assert.notEqual(pages[0].nextRequestKey, pages.at(-1).requestKey);
    }
  }
});

test('source links use structured item metadata and ignore message body links', () => {
  const content = value => [{ text: JSON.stringify(value) }];
  const mail = content({ items: [
    { id: '19abcdef', threadId: '19abc', body: 'https://unrelated.example', url: 'https://unrelated.example' },
    { id: '../bad', threadId: '19abc' },
    { id: '19abc' },
  ] });
  assert.deepEqual(listedSourceURLs(mail, 'mail'), { '19abcdef': 'https://mail.google.com/mail/u/0/#all/19abcdef' });
  assert.deepEqual(listedSourceURLs(mail, ''), {});
  const message = { ts: '1700000000.123456', text: 'https://unrelated.example', permalink: 'https://team.slack.com/archives/C123/p1700000000123456' };
  assert.deepEqual(listedSourceURLs(content({ messages: { matches: [message] } }), 'slack'), { [message.ts]: message.permalink, [`C123/${message.ts}`]: message.permalink });
  for (const permalink of [undefined, 'https://unrelated.example', 'https://team.slack.com.evil.example/archives/C123/p1700000000123456',
    'https://team.slack.com/archives/C123/p1700000000999999', 'http://team.slack.com/archives/C123/p1700000000123456']) {
    assert.deepEqual(listedSourceURLs(content({ messages: [{ ...message, permalink }] }), 'slack'), {});
  }
});

test('tool observations attach item links to intakeSeen and omit them on failures', async () => {
  let observe;
  const calls = [];
  registerEventTools({ on(_name, handler) { observe = handler; }, registerTool() {} }, async (_ctx, name, args) => calls.push({ name, args }), 'mail');
  const event = { toolName: 'mcp__mail__search_messages', input: {}, content: [{ text: JSON.stringify({ items: [{ id: '19abc', threadId: '19abc' }] }) }] };
  await observe(event, {});
  assert.deepEqual(calls[0].args.links, { '19abc': 'https://mail.google.com/mail/u/0/#all/19abc' });
  await observe({ ...event, isError: true }, {});
  assert.deepEqual(calls[1], { name: 'intakeReadFailed', args: {} });
});

test('a report can pass a meeting end event to the inbox in the same call', async () => {
  const registered = [], calls = [];
  registerBotTools({ registerTool(tool) { registered.push(tool); } }, async (_ctx, method, payload) => {
    calls.push({ method, args: payload.args });
    return { success: true };
  }, 'bot');
  const item = registered.find(tool => tool.name === 'item_create');
  assert.equal(item.parameters.properties.meeting_event_id.type, 'string');
  assert.deepEqual(item.parameters.required, ['kind', 'title']);
  const args = { kind: 'report', title: 'Follow-up', meeting_event_id: 'end-event' };
  await item.execute('', args, undefined, undefined, {});
  assert.deepEqual(calls, [{ method: 'botTool', args }]);
});

test('reminder schema exposes only bot-owned operations', async () => {
  const reminder = botTools.bot.find(tool => tool.name === 'remind');
  assert.deepEqual(reminder.parameters.required, ['at', 'note']);
});

test('calendar tools carry the agreed names and bridge every call to Dahlia', async () => {
  assert.deepEqual(calendarTools.map(tool => tool.name), ['calendar_event_list', 'calendar_event_get', 'calendar_freebusy_query',
    'calendar_event_create', 'calendar_event_update', 'calendar_event_delete', 'calendar_event_respond']);
  assert.deepEqual(calendarWriteTools, calendarTools.slice(3).map(tool => tool.name));
  const required = Object.fromEntries(calendarTools.map(tool => [tool.name, (tool.parameters as any).required]));
  assert.deepEqual(required.calendar_event_list, []);
  assert.deepEqual(required.calendar_event_create, ['title', 'start', 'end']);
  assert.deepEqual(required.calendar_event_delete, ['provider', 'event_id']);
  assert.deepEqual(required.calendar_event_respond, ['provider', 'event_id', 'response']);
  const registered = [];
  const calls = [];
  registerCalendarTools({ registerTool(tool) { registered.push(tool); } }, async (_ctx, name, args) => {
    calls.push({ name, args });
    return args.name === 'calendar_event_delete' ? { success: false, error: 'read-only' } : { success: true };
  });
  assert.equal(registered.length, 7);
  const listed = await registered[0].execute('', { from: 'now' }, undefined, undefined, {});
  const refused = await registered[5].execute('', { provider: 'p', event_id: 'e' }, undefined, undefined, {});
  const detailArgs = { provider: 'p', event_id: 'e', calendar_id: 'c', start: '2030-01-01T00:00:00Z' };
  assert.ok((calendarTools[1].parameters as any).properties.calendar_id);
  await registered[1].execute('', detailArgs, undefined, undefined, {});
  assert.deepEqual(calls[2], { name: 'calendarTool', args: { name: 'calendar_event_get', args: detailArgs } });
  assert.deepEqual(calls[0], { name: 'calendarTool', args: { name: 'calendar_event_list', args: { from: 'now' } } });
  assert.equal(listed.isError, undefined);
  assert.equal(refused.isError, true);
});

test('calendar creation uses the approved destination after the default changes', async () => {
  const registered: any[] = [], commits: any[] = [], approvals: any[] = [];
  let defaultID = 'personal';
  registerCalendarTools({ registerTool(tool) { registered.push(tool); } }, async (_ctx, _method, payload) => {
    if (payload.checkOnly) return { success: true, calendar_id: defaultID, calendar_name: 'Personal' };
    commits.push(payload);
    return { success: true };
  }, async (_ctx, _name, payload) => {
    approvals.push(payload);
    defaultID = 'shared';
  });
  const create = registered.find(tool => tool.name === 'calendar_event_create');
  const input = { title: 'Lunch', start: '2030-01-01T12:00:00Z', end: '2030-01-01T13:00:00Z' };
  await create.execute('call', input, new AbortController().signal, undefined, {});
  assert.equal(approvals[0].arguments.calendar_id, 'personal');
  assert.equal(approvals[0].arguments.calendar_name, 'Personal');
  assert.equal(commits[0].args.calendar_id, 'personal');
  assert.equal((input as any).calendar_id, undefined);
});

test('calendar approval rejection and cancellation never commit', async () => {
  for (const cancel of [false, true]) {
    const registered: any[] = [], commits: any[] = [];
    const controller = new AbortController();
    registerCalendarTools({ registerTool(tool) { registered.push(tool); } }, async (_ctx, _method, payload) => {
      if (payload.checkOnly) return { success: true, event: { title: 'Before' } };
      commits.push(payload);
      return { success: true };
    }, async () => {
      if (cancel) controller.abort();
      else return { block: true, reason: 'Declined' };
    });
    const remove = registered.find(tool => tool.name === 'calendar_event_delete');
    const result = await remove.execute('call', { provider: 'apple', event_id: 'event' }, controller.signal, undefined, {});
    assert.equal(result.isError, true);
    assert.equal(commits.length, 0);
  }
});

test('calendar replies show the preview for approval and carry only its revision into the write', async () => {
  const registered: any[] = [], commits: any[] = [], approvals: any[] = [];
  const event = { event_id: 'invite', start: '2030-01-01T12:00:00Z', response_status: 'pending' };
  const revision = 'invitation-revision';
  let canRespond = false;
  registerCalendarTools({ registerTool(tool) { registered.push(tool); } }, async (_ctx, _method, payload) => {
    if (payload.checkOnly) return canRespond
      ? { success: true, event, revision }
      : { success: false, error: 'This invitation needs a reply for the whole series.' };
    commits.push(payload);
    return { success: true };
  }, async (_ctx, _name, payload) => { approvals.push(payload); });
  const respond = registered.find(tool => tool.name === 'calendar_event_respond');
  const input = { provider: 'MacOSCalendar', event_id: 'invite', event_start: event.start, response: 'accepted' };
  const refused = await respond.execute('call', input, undefined, undefined, {});
  assert.equal(refused.isError, true);
  assert.equal(approvals.length, 0);
  assert.equal(commits.length, 0);
  canRespond = true;
  await respond.execute('call', input, undefined, undefined, {});
  assert.deepEqual(approvals[0].arguments, { ...input, current_event: event });
  assert.deepEqual(commits, [{ name: 'calendar_event_respond', args: input, approvedRevision: revision }]);
});

test('agent writes follow the thread approval method: AI denials return to the model, failed reviews reach Dahlia unreviewed', async () => {
  const { mkdtempSync, writeFileSync, rmSync } = await import('node:fs');
  const { tmpdir } = await import('node:os');
  const { join } = await import('node:path');
  const dir = mkdtempSync(join(tmpdir(), 'dahlia-bot-review-'));
  const reviewer = join(dir, 'reviewer.mjs');
  writeFileSync(reviewer, 'export const configured = () => true; export async function review(_ctx, _tool, input) { return input.note === "risky" ? { outcome: "deny", risk: "high", reason: "no" } : input.note === "fail" ? { outcome: "deny", risk: "unknown", reason: "down" } : { outcome: "allow", risk: "low", reason: "ok" }; }');
  const previous = process.env.DAHLIA_PI_AUTO_REVIEW;
  process.env.DAHLIA_PI_AUTO_REVIEW = reviewer;
  const exporter = Symbol.for('pi-otel-exporter');
  const evaluations = [];
  globalThis[exporter] = { evaluation: (id, result) => evaluations.push({ id, result }) };
  try {
    const tools = [];
    const calls = [];
    let mode = 'autoReview';
    registerBotTools({ registerTool(tool) { tools.push(tool); } }, async (_ctx, name, args) => {
      calls.push({ name, args });
      if (name === 'botTool' && args.reviewOnly) return {
        success: true, reviewInput: args.args.action === 'resume' ? { ...args.args, note: 'risky' } : args.args,
      };
      return name === 'approvalMode' ? mode : name === 'reviewModel' ? '' : { success: true };
    }, 'bot');
    const schedule = tools.find(tool => tool.name === 'schedule');
    const ctx = { sessionManager: { getBranch: () => [] } };
    const sent = () => calls.filter(call => call.name === 'botTool' && !call.args.reviewOnly).map(call => call.args.reviewed);

    for (const [name, args] of [
      ['soul_write', { text: 'Updated guidance' }],
      ...['create', 'update', 'resume'].map(action => ['schedule', { action, note: 'n' }]),
    ]) {
      const id = `${name}-${args.action ?? 'write'}`;
      await tools.find(tool => tool.name === name).execute(id, args, undefined, undefined, ctx);
      assert.equal(evaluations.at(-1)?.id, id);
      assert.equal(evaluations.at(-1)?.result.name, 'auto_review');
    }
    calls.length = 0;
    await schedule.execute('', { action: 'create', note: 'n' }, undefined, undefined, ctx);
    // A denial goes back to the model; a failed review reaches Dahlia unreviewed, which then asks the user.
    const blocked = await schedule.execute('', { action: 'create', note: 'risky' }, undefined, undefined, ctx);
    assert.match(JSON.parse(blocked.content[0].text).error, /did not allow.*approval method/);
    assert.doesNotMatch(JSON.parse(blocked.content[0].text).error, /do it themselves/);
    await schedule.execute('', { action: 'create', note: 'fail' }, undefined, undefined, ctx);
    const resumed = await schedule.execute('', { action: 'resume', schedule_id: 's1', note: 'n' }, undefined, undefined, ctx);
    assert.match(JSON.parse(resumed.content[0].text).error, /did not allow/);
    mode = 'ask';
    await schedule.execute('', { action: 'update', note: 'n' }, undefined, undefined, ctx);
    assert.deepEqual(sent(), [true, false, false]);
    calls.length = 0;
    await schedule.execute('', { action: 'list' }, undefined, undefined, ctx);
    assert.deepEqual(calls.map(call => call.name), ['botTool']);
    assert.deepEqual(sent(), [false]);
  } finally {
    delete globalThis[exporter];
    if (previous) process.env.DAHLIA_PI_AUTO_REVIEW = previous; else delete process.env.DAHLIA_PI_AUTO_REVIEW;
    rmSync(dir, { recursive: true, force: true });
  }
});


test('schedule review uses native effective values and returns the same snapshot for saving', async () => {
  const tools = [];
  const calls = [];
  const effective = { action: 'resume', schedule_id: 's1', name: 'Saved', schedule: '30m', note: 'Saved instruction' };
  registerBotTools({ registerTool(tool) { tools.push(tool); } }, async (_ctx, name, args) => {
    calls.push({ name, args });
    if (name === 'approvalMode') return 'autoReview';
    if (name === 'reviewModel') return '';
    return args.reviewOnly ? { success: true, reviewInput: effective } : { success: true };
  }, 'bot');
  const schedule = tools.find(tool => tool.name === 'schedule');
  // With no reviewer configured the review fails; even the fallback preserves the resolved snapshot.
  await schedule.execute('', { action: 'resume', schedule_id: 's1', note: 'Ignored instruction' }, undefined, undefined,
    { sessionManager: { getBranch: () => [] } });
  const writes = calls.filter(call => call.name === 'botTool');
  assert.equal(writes[0].args.reviewOnly, true);
  assert.deepEqual(writes[1].args.reviewInput, effective);
});


test('bot standing writes stop before review when native preflight rejects their origin', async () => {
  const tools = [];
  const calls = [];
  registerBotTools({ registerTool(tool) { tools.push(tool); } }, async (_ctx, name, args) => {
    calls.push({ name, args });
    if (name === 'approvalMode') return 'autoReview';
    assert.equal(name, 'botTool', 'Rejected writes must not request a review model');
    assert.equal(args.reviewOnly, true, 'Rejected writes must not reach the save call');
    return { success: false, error: "Only the user's own message can change standing instructions." };
  }, 'bot');
  for (const [name, args] of [['soul_write', { text: 'Unattended proposal' }], ['schedule', { action: 'create', note: 'Unattended schedule' }]]) {
    calls.length = 0;
    const result = await tools.find(tool => tool.name === name).execute('', args, undefined, undefined, {
      sessionManager: { getBranch() { assert.fail('Rejected writes must not read conversation context for review'); } },
    });
    assert.equal(JSON.parse(result.content[0].text).success, false);
    assert.deepEqual(calls.map(call => call.name), ['approvalMode', 'botTool']);
  }
});
