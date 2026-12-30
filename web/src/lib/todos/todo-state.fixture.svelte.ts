import type { Firestore } from "firebase/firestore";
import { TodoState } from "./todo-state.svelte";

/** make a todo state with no account, inside an effect root as a page would give it. */
export function todoState(): TodoState {
  let state: TodoState | undefined;
  $effect.root(() => {
    state = new TodoState({} as Firestore, "uid");
  });
  if (state === undefined) throw new Error("no todo state");
  return state;
}
