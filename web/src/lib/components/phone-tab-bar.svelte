<!-- @component The phone's bar of views, floating at the bottom of the screen: Inbox, Snoozed, Todos (while todos are on), Done and More (its dot red while a send failed), and a round Search button beside it. The current view's tab is lit, More for a view only it reaches; a tap on the current tab glides the list to its top, on another shows that view. A touch swipe along the tabs shows the neighboring view, lighting it while the finger is down. It steps aside while a text field has the keyboard up. -->
<script lang="ts">
  import CircleCheck from "@lucide/svelte/icons/circle-check";
  import Clock from "@lucide/svelte/icons/clock";
  import Ellipsis from "@lucide/svelte/icons/ellipsis";
  import Inbox from "@lucide/svelte/icons/inbox";
  import ListTodo from "@lucide/svelte/icons/list-todo";
  import Search from "@lucide/svelte/icons/search";
  import { prefersReducedMotion } from "svelte/motion";
  import { SWIPE_START, swipeStarts, swipeTarget } from "../bar-swipe";
  import { getMailState } from "../mail-state.svelte";
  import { screenKeyboard } from "../screen-keyboard.svelte";
  import { VIEW_TITLES } from "../views";
  import type { IconType } from "./icons";
  import IndicatorDot from "./indicator-dot.svelte";

  let {
    moreOpen,
    problem,
    failed,
    searchTitle,
    onMore,
    onSearch,
  }: {
    /** whether the More sheet is open */
    moreOpen: boolean;
    /** whether something in More needs attention (the @hafa.cc address isn't set up) */
    problem: boolean;
    /** how many sends failed (the Outbox, in More), which outweighs `problem` */
    failed: number;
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

  const currentIndex = $derived(
    tabs.findIndex((tab) => tab.kind === mail.view.kind),
  );

  // How far back, in ms, the finger's recent moves count toward its speed at release.
  const VELOCITY_WINDOW = 100;

  type Swipe = {
    pointerId: number;
    startX: number;
    startY: number;
    swiping: boolean;
    samples: { x: number; time: number }[];
  };
  let swipe: Swipe | null = null;
  // The tab lit while a swipe is under way, in place of the current one.
  let swipeLit = $state<number | null>(null);
  // Set when a swipe ends, so the click the browser sends after it doesn't also tap a tab.
  let swallowClick = false;
  const litIndex = $derived(swipeLit ?? currentIndex);

  function onPointerDown(event: PointerEvent) {
    swallowClick = false;
    if (event.pointerType !== "touch" || currentIndex < 0) swipe = null;
    else
      swipe = {
        pointerId: event.pointerId,
        startX: event.clientX,
        startY: event.clientY,
        swiping: false,
        samples: [{ x: event.clientX, time: event.timeStamp }],
      };
  }

  function onPointerMove(event: PointerEvent, nav: HTMLElement) {
    if (swipe?.pointerId !== event.pointerId) return;
    const dx = event.clientX - swipe.startX;
    const dy = event.clientY - swipe.startY;
    if (!swipe.swiping) {
      if (swipeStarts(dx, dy)) {
        swipe.swiping = true;
        nav.setPointerCapture(event.pointerId);
      } else if (Math.abs(dy) > Math.abs(dx) && Math.abs(dy) > SWIPE_START) {
        swipe = null;
        return;
      }
    }
    swipe.samples.push({ x: event.clientX, time: event.timeStamp });
    swipe.samples = swipe.samples.filter(
      (sample) => event.timeStamp - sample.time <= VELOCITY_WINDOW,
    );
    if (swipe.swiping)
      swipeLit = swipeTarget(currentIndex, tabs.length, dx, window.innerWidth);
  }

  function onPointerUp(event: PointerEvent) {
    if (swipe?.pointerId !== event.pointerId) return;
    const ended = swipe;
    swipe = null;
    swipeLit = null;
    if (!ended.swiping || currentIndex < 0) return;
    swallowClick = true;
    const [first] = ended.samples.filter(
      (sample) => event.timeStamp - sample.time <= VELOCITY_WINDOW,
    );
    const elapsed = first ? event.timeStamp - first.time : 0;
    const velocity =
      first && elapsed > 0 ? (event.clientX - first.x) / elapsed : 0;
    const target = swipeTarget(
      currentIndex,
      tabs.length,
      event.clientX - ended.startX,
      window.innerWidth,
      velocity,
    );
    const tab = tabs[target];
    if (target !== currentIndex && tab) mail.pickView({ kind: tab.kind });
  }

  function onPointerCancel(event: PointerEvent) {
    if (swipe?.pointerId !== event.pointerId) return;
    swipe = null;
    swipeLit = null;
  }

  function onClickCapture(event: MouseEvent) {
    if (!swallowClick) return;
    swallowClick = false;
    event.stopPropagation();
    event.preventDefault();
  }

  function pick(kind: TabKind) {
    if (mail.view.kind === kind) {
      window.scrollTo({
        top: 0,
        left: 0,
        behavior: prefersReducedMotion.current ? "instant" : "smooth",
      });
    } else mail.pickView({ kind });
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
      "flex-1 min-w-0 h-[60px] p-1 flex rounded-full bg-surface-raised shadow-pop touch-pan-y",
      !screenKeyboard.typing && "pointer-events-auto",
    ]}
    onpointerdown={onPointerDown}
    onpointermove={(event) => onPointerMove(event, event.currentTarget)}
    onpointerup={onPointerUp}
    onpointercancel={onPointerCancel}
    onclickcapture={onClickCapture}
  >
    {#each tabs as tab, index (tab.kind)}
      {@const current = mail.view.kind === tab.kind}
      <button
        type="button"
        aria-current={current ? "page" : undefined}
        onclick={() => pick(tab.kind)}
        class={[tabClass, index === litIndex ? litClass : plainClass]}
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
      aria-label={failed > 0
        ? `More. ${failed} couldn't send`
        : problem
          ? "More. Your @hafa.cc address isn't set up"
          : "More"}
      onclick={onMore}
      class={[tabClass, onTab ? plainClass : litClass]}
    >
      <IndicatorDot
        show={problem || failed > 0}
        tone={failed > 0 ? "danger" : "warning"}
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
