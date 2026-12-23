export function enableSteering(session, model) {
  let ready=false, pending;
  const report=(steering,sequence)=>console.log(JSON.stringify({steering,sequence}));
  async function receive(message) {
    const sequence=message?.steer;
    if (!Number.isSafeInteger(sequence)) return;
    if (!ready || !session.isStreaming || pending || (message.images?.length && !model.input.includes("image"))) {
      report("declined",sequence);
      return;
    }
    pending=sequence;
    try {
      const images=message.images?.map(data=>({type:"image",mimeType:"image/jpeg",data}));
      await session.steer(message.prompt,images);
    } catch {
      if (pending===sequence) {
        pending=undefined;
        report("declined",sequence);
      }
    }
  }
  process.on("message",receive);
  const unsubscribe=session.subscribe(event=>{
    if (event.type!=="message_start" || event.message.role!=="user") return;
    if (!ready) {
      ready=true;
      report("ready");
    } else if (pending) {
      report("consumed",pending);
      pending=undefined;
    }
  });
  return ()=>{
    process.off("message",receive);
    unsubscribe();
    session.clearQueue();
  };
}
