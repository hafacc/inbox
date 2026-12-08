<!-- @component The phone's bar of views, floating at the bottom of the screen: Inbox, Snoozed, Todos (while todos are on), Done and More, and a round Search button beside it. The current view's tab is lit, More for a view only it reaches; a tap on the current tab glides the list to its top, on another shows that view. It steps aside while a text field has the keyboard up. -->
<script lang="ts">
  import CircleCheck from "@lucide/svelte/icons/circle-check";
  import Clock from "@lucide/svelte/icons/clock";
  import Ellipsis from "@lucide/svelte/icons/ellipsis";
  import Inbox from "@lucide/svelte/icons/inbox";
  import ListTodo from "@lucide/svelte/icons/list-todo";
  import Search from "@lucide/svelte/icons/search";
  import { prefersReducedMotion } from "svelte/motion";
  import { getMailState } from "../mail-state.svelte";
  import { screenKeyboard } from "../screen-keyboard.svelte";
  import { VIEW_TITLES } from "../views";
  import type { IconType } from "./icons";
  import IndicatorDot from "./indicator-dot.svelte";

  let {
    moreOpen,
    problem,
    searchTitle,
    onMore,
    onSearch,
  }: {
    /** whether the More sheet is open */
    moreOpen: boolean;
    /** whether something in More needs attention (the @hafa.cc address isn't set up) */
    problem: boolean;
    /** the Search button's tooltip, with its key */
    searchTitle: string;
    /** open the More sheet */
    onMore: () => void;
    /** open search */
    onSearch: () => void;
  } = $props();

  const mail = getMailState();

  type TabKind = "inbox" | "snoozed" | "todos" | "done";
  const TABS: { kind: TabKind; icon: IconType }[] = [
    { kind: "inbox", icon: Inbox },
    { kind: "snoozed", icon: Clock },
    { kind: "todos", icon: ListTodo },
    { kind: "done", icon: CircleCheck },
  ];

  const tabs = $derived(
    TABS.filter((tab) => tab.kind !== "todos" || mail.todos.enabled),
  );
  const onTab = $derived(tabs.some((tab) => tab.kind === mail.view.kind));

  function pick(kind: TabKind) {
    if (mail.view.kind === kind) {
      window.scrollTo({
        top: 0,
        left: 0,
        behavior: prefersReducedMotion.current ? "instant" : "smooth",
      });
    } else mail.setView({ kind });
  }

  const tabClass =
    "flex-1 min-w-0 flex flex-col items-center justify-center gap-[3px] rounded-[26px] text-[11px] leading-none transition-colors duration-150";
  const litClass = "bg-accent-soft text-accent-strong font-semibold";
  const plainClass =
    "text-text-secondary font-medium active:bg-surface-hover hover:text-text";
</script>

<div
  class={[
    "fixed z-[12] inset-x-0 bottom-0 pt-2.5 pb-safe-4 px-safe-4 flex items-center gap-2 bg-linear-to-t from-bg from-55% to-transparent pointer-events-none transition-[translate,opacity] duration-200 ease-out",
    screenKeyboard.typing &&
      "translate-y-[calc(100%+1rem+var(--safe-bottom))] opacity-0",
  ]}
>
  <nav
    aria-label="Views"
    class={[
      "flex-1 min-w-0 h-[60px] p-1 flex rounded-full bg-surface-raised shadow-pop",
      !screenKeyboard.typing && "pointer-events-auto",
    ]}
  >
    {#each tabs as tab (tab.kind)}
      {@const current = mail.view.kind === tab.kind}
      <button
        type="button"
        aria-current={current ? "page" : undefined}
        onclick={() => pick(tab.kind)}
        class={[tabClass, current ? litClass : plainClass]}
      >
        <tab.icon class="w-[22px] h-[22px]" aria-hidden="true" />
        <span class="max-w-full truncate">{VIEW_TITLES[tab.kind]}</span>
      </button>
    {/each}
    <button
      type="button"
      aria-haspopup="dialog"
      aria-expanded={moreOpen}
      aria-current={onTab ? undefined : "page"}
      aria-label={problem ? "More. Your @hafa.cc address isn't set up" : "More"}
      onclick={onMore}
      class={[tabClass, onTab ? plainClass : litClass]}
    >
      <IndicatorDot
        show={problem}
        tone="warning"
        ring={onTab
          ? "var(--color-surface-raised)"
          : "var(--color-accent-soft)"}
      >
        <Ellipsis class="w-[22px] h-[22px]" aria-hidden="true" />
      </IndicatorDot>
      <span class="max-w-full truncate">More</span>
    </button>
  </nav>
  <button
    type="button"
    aria-label="Search"
    title={searchTitle}
    onclick={onSearch}
    class={[
      "w-[60px] h-[60px] shrink-0 flex items-center justify-center rounded-full bg-surface-raised text-text shadow-pop active:bg-surface-hover",
      !screenKeyboard.typing && "pointer-events-auto",
    ]}
  >
    <Search class="w-[22px] h-[22px]" aria-hidden="true" />
  </button>
</div>
