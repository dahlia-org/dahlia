import type { ToolAccess } from "../src/contract/provider";

export const reviewCode="  SELECT '<&>';  \n";
export const reviewAnswer=`選択した要約だけを振り返りました\n\n**例** · \`inline\`\n\n\`\`\`sql\n${reviewCode}\n\`\`\``;

export async function exerciseNewChat(
  find:(selector:string,text?:string)=>Promise<HTMLElement>,
  type:(selector:string,value:string)=>Promise<void>,
  waitFor:(check:()=>boolean)=>Promise<void>,
) {
  const click=async (selector:string,text?:string)=>(await find(selector,text)).click();
  const fresh='.thread-bar button[aria-label="新しい会話"]:enabled';
  const starter='.new-chat .starter-list button';
  const send='.composer button.primary:enabled';
  const question='.composer textarea[aria-label="質問"]';
  await click(starter,'発言を振り返る');
  await type('.reference-picker input','動作確認');
  await click('.reference-meeting button','要約');
  await find('.reference-review pre','# 要約');
  await click('.reference-review button','参照に追加');
  await find('.reference-chips summary','動作確認');
  const field=await find(question) as HTMLTextAreaElement;
  if (!field.value.startsWith('/skill:meeting-reviewer ') || document.querySelector('.chat article')) throw new Error('Unexpected review submission');
  await click(send,'質問を送信');
  await find('.chat article[data-role=assistant]','選択した要約だけを振り返りました');
  const article='.chat article[data-role=assistant]';
  const draft='回答を読みながら書きかけの質問';
  await type(question,draft);
  const code=await find(`${article} .chat-code-bar button[aria-label="コードをコピー"]`);
  if (document.querySelectorAll(`${article} .chat-code`).length!==1) throw new Error('Inline code has a copy control');
  code.focus();
  code.click();
  await waitFor(()=>code.dataset.status==='failed');
  if (!code.innerText.includes('再試行') || document.activeElement!==code) throw new Error('Missing retry feedback');
  code.click();
  await waitFor(()=>code.dataset.status==='copied');
  await click(`${article} > .reply-meta button[aria-label="発言をコピー"]`);
  await find(`${article} > .reply-meta .chat-copy`,'コピーしました');
  if ((await find(question) as HTMLTextAreaElement).value!==draft || document.querySelectorAll('.chat article').length!==2) throw new Error('Copy changed the conversation');
  await type(question,'');
  await click(fresh);
  await click(starter,'直近30日');
  await click('.project-scope button[aria-label="整理の範囲を外す"]');
  await find('.composer .chat-options');
  await type(question,'');
  await click(starter,'直近30日');
  const scope=await find('.project-scope','今回だけ');
  if (scope.scrollWidth>scope.clientWidth+1 || document.querySelector('.chat article,.composer .chat-options,.reference-trigger')) throw new Error('Unexpected project scope');
  await click(send,'質問を送信');
  await find('.project-changes','議事録の根拠を示す');
  await find('.tool-review .review-disclosure','すべての会議');
  await click('.tool-review button:enabled','変更を保存');
  await find('.tool-review','会議の所属を変更');
  await find('.project-changes','開発');
  await click('.tool-review button:enabled','拒否');
  await find('.chat article[data-role=assistant]','指示だけを更新しました');
  await click('.work-toggle[aria-expanded=false][aria-description="操作 4 件"]');
  await find('.chat-operation[data-state=declined] summary','会議の所属を変更');
  await find('.chat-operation[data-state=completed] summary','プロジェクトを変更');
  await click(fresh);
  await find(starter,'発言を振り返る');
}

export async function organizeReply(tools:ToolAccess) {
  const call=async(name:string,args:object={})=>JSON.parse(await tools.execute(name,args));
  if (tools.definitions.some(item=>item.name==='get_meeting_transcript' || item.name==='thread_search')) throw new Error('Unexpected tools');
  const project=(await call('query_projects')).projects.find((item:{name:string})=>item.name==='開発');
  const meeting=(await call('query_meetings')).meetings.find((item:{title:string})=>item.title==='動作確認');
  if (!project || !meeting) throw new Error('Missing review targets');
  const {project_id,revision}=project;
  const saved=await call('update_project',{project_id,revision,description:'議事録の根拠を示す'});
  const refused=await call('set_meeting_project_assignment',{meeting_id:meeting.id,project_id,expected_project_id:meeting.project_id});
  if (!saved.changed || refused.approval!=='declined') throw new Error('Wrong project decisions');
  return '指示だけを更新しました';
}
