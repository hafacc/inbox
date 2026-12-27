<!-- @component a round 56 px button in a bottom corner of a phone's screen (the side every round button shares, `cornerSide`): a tap runs `onTap`, and a press dragged down from it lifts the button to follow the finger, letting go snapping it to the nearer bottom corner. -->
<script lang="ts">
  import {
    cornerDragStarts,
    cornerSide as nearerSide,
  } from "@inbox/shared/hold";
  import type { Snippet } from "svelte";
  import { tick } from "svelte";
  import { prefersReducedMotion } from "svelte/motion";
  import { cornerSide } from "../corner-side.svelte";
  import { swallowReleaseClick } from "../hold";
  import { screenKeyboard } from "../screen-keyboard.svelte";
  import type { IconType } from "./icons";
  import { portal } from "./phone";

  let {
    label,
    title,
    icon: Icon,
    bottom,
    hidden = false,
    onTap,
    above,
  }: {
    /** its name, read out */
    label: string;
    /** its tooltip, when it has a key */
    title?: string;
    /** its glyph */
    icon: IconType;
    /** how far its stack sits from the window's bottom, as CSS */
    bottom: string;
    /** whether it steps aside while the list scrolls down */
    hidden?: boolean;
    /** a tap */
    onTap: () => void;
    /** what stacks above it, moving with it (New todo) */
    above?: Snippet;
  } = $props();

  // How long after a lift lets go its trailing click is swallowed.
  const RELEASE_CLICK_MS = 400;
  // How long it takes to ease into its corner.
  const SNAP_MS = 200;

  let button = $state<HTMLButtonElement>();
  let stack = $state<HTMLDivElement>();
  let press: { pointerId: number; x: number; y: number } | null = null;
  // While lifted: how far the finger has moved from where it pressed.
  let drag = $state<{ x: number; y: number } | null>(null);

  function onPointerDown(event: PointerEvent) {
    if (event.button !== 0 || button === undefined) return;
    try {
      button.setPointerCapture(event.pointerId);
    } catch {
      // A pointer the browser no longer tracks can't be captured; the press still works.
    }
    press = { pointerId: event.pointerId, x: event.clientX, y: event.clientY };
  }

  function onPointerMove(event: PointerEvent) {
    const held = press;
    if (held === null || held.pointerId !== event.pointerId) return;
    if (drag === null) {
      if (!cornerDragStarts(held.y, event.clientY)) return;
      navigator.vibrate?.(15);
    }
    drag = { x: event.clientX - held.x, y: event.clientY - held.y };
  }

  async function onPointerUp(event: PointerEvent, canceled: boolean) {
    const held = press;
    if (held === null || held.pointerId !== event.pointerId) return;
    press = null;
    if (drag === null) return;
    swallowReleaseClick(window, RELEASE_CLICK_MS);
    const before = stack?.getBoundingClientRect();
    if (!canceled) cornerSide.set(nearerSide(event.clientX, window.innerWidth));
    drag = null;
    await tick();
    const after = stack?.getBoundingClientRect();
    if (stack === undefined || before === undefined || after === undefined) {
      return;
    }
    if (prefersReducedMotion.current) return;
    // Drawn where the finger left it, then eased into its corner.
    stack.animate(
      [
        {
          transform: `translate(${before.left - after.left}px, ${before.top - after.top}px)`,
        },
        { transform: "none" },
      ],
      { duration: SNAP_MS, easing: "ease-out" },
    );
  }

  const offset = $derived(
    drag !== null ? `translate(${drag.x}px, ${drag.y}px)` : undefined,
  );
</script>

<div class="contents">
  <div
    {@attach portal}
    bind:this={stack}
    style:bottom
    style:transform={offset}
    class={[
      "sm:hidden",
      "fixed z-[25] flex flex-col gap-3",
      cornerSide.side === "left"
        ? "left-safe-4 items-start"
        : "right-safe-4 items-end",
      drag === null && "transition-[translate,opacity] duration-200 ease-out",
      // A text field has focus on a touch screen: the button keeps out of the way below the
      // keyboard, as on Android, rather than riding above it over what is being typed.
      (hidden || screenKeyboard.typing) &&
        drag === null &&
        "translate-y-[calc(100%+6rem+var(--safe-bottom))] opacity-0 pointer-events-none",
    ]}
  >
    {@render above?.()}
    <button
      bind:this={button}
      type="button"
      aria-label={label}
      {title}
      onpointerdown={onPointerDown}
      onpointermove={onPointerMove}
      onpointerup={(event) => onPointerUp(event, false)}
      onpointercancel={(event) => onPointerUp(event, true)}
      oncontextmenu={(event) => event.preventDefault()}
      onclick={onTap}
      class={[
        "w-14 h-14 flex items-center justify-center rounded-full bg-accent text-on-accent touch-none select-none [-webkit-touch-callout:none] hover:bg-accent-strong transition-[background-color,scale,box-shadow] duration-150",
        drag !== null
          ? "scale-110 shadow-[0_12px_28px_-8px_rgb(0_0_0/0.45)]"
          : "shadow-pop",
      ]}
    >
      <Icon class="w-6 h-6" aria-hidden="true" />
    </button>
  </div>
</div>
