import { useEffect, useState } from "react";
import { sameOccurrence, type AgendaItem, type CalendarRequests, type EventPreview } from "../../contract/calendar";
import type { RequestClient } from "../../contract/request";
import { requestError } from "../language";

const previews = new WeakMap<AgendaItem, Promise<EventPreview>>();
type Result = {item:AgendaItem; preview?:EventPreview; error?:string};

export function useEventPreview(api:RequestClient<CalendarRequests>, item:AgendaItem) {
  const [result, setResult] = useState<Result>();
  useEffect(()=>{
    let current = true;
    const {event, start} = item;
    const request = previews.get(item) ?? api.eventPreview({event, start});
    previews.set(item, request);
    request.then(preview=>{ if (current) setResult({item, preview}); }, reason=>{
      if (previews.get(item) === request) previews.delete(item);
      if (current) setResult({item, error:requestError(reason)});
    });
    return ()=>{ current = false; };
  }, [api, item]);
  return result && sameOccurrence(result.item,item) ? result : {item};
}
