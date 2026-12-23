import { expect, test } from "bun:test";
import { savedModelState } from "../src/ui/agents/automation-model";

test("a second autosave starts from the saved model even before refresh", () => {
  const first={provider:"test",model:"first"};
  const next={provider:"test",model:"next"};
  const state={unattended:first,intake:first,defaultModel:first,accountRevision:3};
  const saved=savedModelState(state,{unattended:{expected:first,choice:next}});
  expect(saved).toEqual({...state,unattended:next});
  expect(savedModelState(saved,{
    unattended:{expected:next,choice:null},intake:{expected:first,choice:next},
  })).toEqual({...state,unattended:null,intake:next});
});
