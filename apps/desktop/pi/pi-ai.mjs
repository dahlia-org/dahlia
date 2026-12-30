import { anthropicMessagesApi as anthropic } from "@earendil-works/pi-ai/api/anthropic-messages.lazy";
import { googleGenerativeAIApi as google } from "@earendil-works/pi-ai/api/google-generative-ai.lazy";
import { openAIResponsesApi as responses } from "@earendil-works/pi-ai/api/openai-responses.lazy";
import { isGateway } from "../src/contract/gateway.ts";

export { createProvider } from "@earendil-works/pi-ai";

function gatewayStream(stream) {
  return (model,context,options)=>{
    const send=options?.fetch ?? globalThis.fetch;
    const token=options?.apiKey;
    if (!isGateway(model.provider) || !token) throw new Error("Missing workspace sign-in");
    return stream(model,context,{...options,fetch:async(input,init)=>{
      const request=new Request(input,init);
      const url=new URL(request.url);
      if (url.origin!==`https://${model.provider}` || !url.pathname.startsWith("/ai-gateway/") || url.searchParams.has("key")) {
        throw new Error("Unexpected workspace destination");
      }
      request.headers.delete("x-api-key");
      request.headers.delete("x-goog-api-key");
      request.headers.set("authorization",`Bearer ${token}`);
      const response=await send(request,{redirect:"error"});
      if (model.api==="google-generative-ai") await options.onResponse?.({status:response.status,headers:{}},model);
      return response;
    }});
  };
}

function gatewayApi(api) {
  return {...api,stream:gatewayStream(api.stream),streamSimple:gatewayStream(api.streamSimple)};
}

export const anthropicMessagesApi = gatewayApi(anthropic());
export const googleGenerativeAIApi = gatewayApi(google());
export const openAIResponsesApi = gatewayApi(responses());
