<!-- @component A message being written: floating for a new message, or in place inside the thread card for a reply or forward. Body with `*bold*` and `_italic_` styles, a light toolbar, files, From, recipients, the quoted message folded under "…", Send with undo and schedule send; read-only while its send is under way. At phone width it covers the screen, and dragging its top bar down (or Minimize) parks it in a strip at the bottom naming its subject; a tap on the strip opens it again as it was. -->
<script lang="ts">
  import { addressKey, markdownToHtml, quoteHtml } from "@inbox/shared/compose";
  import {
    PARK_STRIP_HEIGHT,
    parksOnRelease,
    parkTitle,
  } from "@inbox/shared/compose-park";
  import { sendChoices } from "@inbox/shared/send-done";
  import { formatSize, formatWakeTime } from "@inbox/shared/time-format";
  import ArrowLeft from "@lucide/svelte/icons/arrow-left";
  import Bold from "@lucide/svelte/icons/bold";
  import CalendarClock from "@lucide/svelte/icons/calendar-clock";
  import ChevronDown from "@lucide/svelte/icons/chevron-down";
  import ChevronUp from "@lucide/svelte/icons/chevron-up";
  import CircleAlert from "@lucide/svelte/icons/circle-alert";
  import Clock from "@lucide/svelte/icons/clock";
  import FileIcon from "@lucide/svelte/icons/file";
  import ImageIcon from "@lucide/svelte/icons/image";
  import Italic from "@lucide/svelte/icons/italic";
  import LinkIcon from "@lucide/svelte/icons/link";
  import Lock from "@lucide/svelte/icons/lock";
  import Maximize2 from "@lucide/svelte/icons/maximize-2";
  import Minimize2 from "@lucide/svelte/icons/minimize-2";
  import Minus from "@lucide/svelte/icons/minus";
  import Paperclip from "@lucide/svelte/icons/paperclip";
  import PencilLine from "@lucide/svelte/icons/pencil-line";
  import RefreshCw from "@lucide/svelte/icons/refresh-cw";
  import Trash2 from "@lucide/svelte/icons/trash-2";
  import TriangleAlert from "@lucide/svelte/icons/triangle-alert";
  import X from "@lucide/svelte/icons/x";
  import { flushSync, onMount, untrack } from "svelte";
  import { prefersReducedMotion } from "svelte/motion";
  import { pushBack } from "../back-stack.svelte";
  import { getComposeHub } from "../compose/compose-hub.svelte";
  import {
    type ComposeImage,
    randomId,
    sendProblem,
  } from "../compose/compose-model";
  import type { Composer } from "../compose/composer.svelte";
  import {
    encryptionMark,
    encryptionNote,
    isEncryptingAddress,
    type RecipientMark,
    warningText,
  } from "../compose/encrypt-send";
  import { type FormatCommand, imageMarkdown } from "../compose/markdown-edit";
  import {
    blockedText,
    failureView,
    isLocked,
    retryView,
  } from "../compose/outbox";
  import { swallowReleaseClick } from "../hold";
  import { isCommandChord, isMacPlatform, touchOnly } from "../keyboard";
  import { getMailState } from "../mail-state.svelte";
  import { cleanMessageHtml } from "../sanitize";
  import { chordTitle } from "../shortcuts";
  import FromPicker from "./from-picker.svelte";
  import HtmlFrame from "./html-frame.svelte";
  import { iconButton } from "./icon-button";
  import {
    menuIcon,
    menuItem,
    menuPanel,
    menuSide,
    moveMenuFocus,
  } from "./menu";
  import MenuSheet from "./menu-sheet.svelte";
  import { phoneWidth } from "./phone";
  import QuoteToggle from "./quote-toggle.svelte";
  import RecipientField from "./recipient-field.svelte";
  import RichEditor from "./rich-editor.svelte";
  import SendMenu from "./send-menu.svelte";

  let {
    composer,
    variant,
    parked = false,
  }: {
    /** the message being written */
    composer: Composer;
    /** floating for a new message, inline inside the thread for an answer */
    variant: "floating" | "inline";
    /** whether it is parked in the strip at the bottom of a phone's screen */
    parked?: boolean;
  } = $props();

  const hub = getComposeHub();
  const mail = getMailState();
  const commandKey = isMacPlatform() ? "⌘" : "Ctrl+";
  const sendKeys = `${commandKey}↵`;
  const otherKeys = isMacPlatform() ? "⇧⌘↵" : "Ctrl+Shift+↵";
  let editor = $state<RichEditor>();
  let imagePicker = $state<HTMLInputElement>();
  let filePicker = $state<HTMLInputElement>();
  let menuOpen = $state(false);
  let photoMenuOpen = $state(false);
  let photoMenu = $state<HTMLElement>();
  // whether the photos being picked go in the message (else they're attached).
  let photosInline = true;
  let minimized = $state(false);
  // A new message takes the whole screen at phone width, where Back closes it.
  const fullScreen = $derived(variant === "floating" && phoneWidth.current);
  const folded = $derived(minimized && !fullScreen);
  let expanded = $state(false);
  let dragging = $state(false);
  let quoteOpen = $state(false);

  const title = $derived(
    composer.mode === "forward"
      ? "Forward"
      : composer.subject.trim() || "New message",
  );
  const stripTitle = $derived(
    parkTitle(
      composer.subject,
      composer.mode === "new"
        ? "new"
        : composer.mode === "forward"
          ? "forward"
          : "reply",
    ),
  );
  // send's own action and the menu's other one: Send & done on a reply, by the setting.
  const choices = $derived(
    sendChoices(
      composer.mode !== "new" && composer.threadId !== null,
      hub.settings.send.sendMarksDone,
    ),
  );
  // a message opened from the Outbox keeps its schedule (or shows why it failed) while edited.
  const outboxEntry = $derived(hub.outboxOf(composer));
  // the menu's "Mark the thread done" for a scheduled send, once changed here; else the setting's,
  // but off for a message opened from the Outbox, whose thread wasn't being answered just now.
  let scheduleDoneChoice = $state<boolean | null>(null);
  const scheduleDone = $derived(
    choices.scheduleDone === null
      ? null
      : (scheduleDoneChoice ??
          (outboxEntry !== null ? false : choices.scheduleDone)),
  );
  // ⌘ (Ctrl) and Shift held while focus is in the composer show the send shortcuts.
  let chordHeld = $state(false);
  let shiftHeld = $state(false);
  let focusWithin = $state(false);
  const keyHints = $derived(focusWithin && chordHeld && !touchOnly());
  const encryption = $derived(hub.encryptionOf(composer));
  // Locked still goes encrypted: Send asks to unlock first, unless the user chose otherwise.
  const mark = $derived(encryptionMark(encryption, composer.sendPlain));
  const encrypted = $derived(mark === "lock");
  // why it goes as is though someone has a key, for Send's tooltip and label
  const warning = $derived(warningText(encryption, composer.sendPlain));
  const encryptionLine = $derived(
    encryptionNote(encryption, composer.sendPlain),
  );
  // Keys of every recipient, looked up in the background for the locks on their chips.
  $effect(() => {
    if (!isEncryptingAddress(composer.from)) return;
    hub.lookUpKeys(
      [...composer.to, ...composer.cc, ...composer.bcc].map(
        (mailbox) => mailbox.email,
      ),
    );
  });
  // The composer steps aside (minimized, or parked on a phone) so Settings shows; its draft stays.
  function openEncryptionSettings() {
    if (fullScreen) void park();
    else if (variant === "floating") minimized = true;
    hub.openEncryptionSettings();
  }
  // A recipient with a key carries the message's mark (encrypted, or could have been); under a
  // warning, one without a key is marked as the reason.
  const markOf = (email: string): RecipientMark => {
    const key = hub.recipientKeys.get(addressKey(email));
    if (typeof key === "string") return mark;
    return key === null && mark === "warning" ? "no-key" : null;
  };
  // While its send is under way the message can't change; canceling the send unlocks it.
  const locked = $derived(isLocked(outboxEntry));
  // a file of its Gmail draft didn't load: nothing changes until it does, so no save drops it.
  const missing = $derived(composer.missingFiles);
  const readOnly = $derived(locked || missing.length > 0);
  const retry = $derived(
    outboxEntry === null ? null : retryView(outboxEntry, mail.now),
  );
  const scheduled = $derived(
    outboxEntry?.status === "waiting" ? outboxEntry : null,
  );
  const failure = $derived(
    outboxEntry?.status === "failed" ? failureView(outboxEntry.error) : null,
  );
  const blocked = $derived(
    outboxEntry === null ? null : blockedText(outboxEntry),
  );
  const showSubject = $derived(
    variant === "floating" || composer.mode === "forward",
  );
  // Object URLs of the inline images, made and freed with the images they show.
  let imageUrls = $state.raw<ReadonlyMap<string, string>>(new Map());
  const quotedHtml = $derived(
    composer.quote !== null && quoteOpen
      ? cleanMessageHtml(quoteHtml(composer.quote), imageUrls).html
      : "",
  );
  const signatureHtml = $derived(
    hub.settings.send.signature.trim() === ""
      ? ""
      : cleanMessageHtml(markdownToHtml(hub.settings.send.signature), new Map())
          .html,
  );
  const statusText = $derived.by(() => {
    if (locked || missing.length > 0) return "";
    if (composer.loadingFiles > 0) return "Adding files…";
    switch (composer.saveStatus) {
      case "saving":
        return "Saving…";
      case "saved":
        return "Saved";
      case "queued":
        return "Saved on this device";
      case "failed":
        return "Not saved";
      default:
        return "";
    }
  });

  $effect.pre(() => {
    const urls = new Map(
      composer.inlineImages.map((image) => [
        image.contentId,
        URL.createObjectURL(
          new Blob([image.data as BlobPart], { type: image.mimeType }),
        ),
      ]),
    );
    imageUrls = urls;
    return () => {
      for (const url of urls.values()) URL.revokeObjectURL(url);
    };
  });

  $effect(() => {
    if (!fullScreen || parked) return;
    return untrack(() => pushBack(() => void hub.close(composer)));
  });

  // Everything at the bottom of the screen sits above the strip while it shows (app.css `--safe-bottom`).
  $effect(() => {
    if (!parked) return;
    document.documentElement.dataset.parked = "";
    return () => {
      delete document.documentElement.dataset.parked;
    };
  });

  const PARK_MS = 220;
  const PARK_EASING = "cubic-bezier(0.33, 1, 0.68, 1)";
  // How far the top bar must move before a press on it counts as a drag.
  const DRAG_SLOP = 8;
  let form = $state<HTMLFormElement>();
  let topBar = $state<HTMLDivElement>();
  // The field that last held the cursor, which gets it back when the message opens again.
  let lastFocus: HTMLElement | null = null;
  let strip = $state<HTMLButtonElement>();
  let barPress: { pointerId: number; startY: number } | null = null;
  let barDragging = false;
  let barDragged = 0;
  let barSamples: { y: number; time: number }[] = [];
  // How long after a drag of the top bar lets go its trailing click is swallowed: it would act on
  // whatever the drag started on.
  const RELEASE_CLICK_MS = 400;
  let parking = false;

  // How far down the composer moves for its top bar to sit where the strip shows.
  function parkOffset(): number {
    if (!form || !topBar) return 0;
    const bottomInset = Number.parseFloat(getComputedStyle(form).paddingBottom);
    return (
      form.clientHeight - bottomInset - PARK_STRIP_HEIGHT - topBar.offsetTop
    );
  }

  function moveTo(from: number, to: number): Animation | null {
    if (!form || prefersReducedMotion.current) return null;
    return form.animate(
      [
        { transform: `translateY(${from}px)` },
        { transform: to === 0 ? "none" : `translateY(${to}px)` },
      ],
      { duration: PARK_MS, easing: PARK_EASING, fill: "forwards" },
    );
  }

  async function park(from = 0) {
    if (parking || parked || !fullScreen) return;
    parking = true;
    const active = document.activeElement;
    // Closes the on-screen keyboard.
    if (active instanceof HTMLElement && form?.contains(active)) active.blur();
    const motion = moveTo(from, parkOffset());
    if (form) form.style.transform = "";
    await motion?.finished.catch(() => {});
    hub.park(composer);
    flushSync();
    motion?.cancel();
    parking = false;
    // Keyboard and screen reader users carry on from the strip.
    strip?.focus({ preventScroll: true });
  }

  function openAgain() {
    hub.unpark();
    // Shown and focused inside the tap, or iOS won't raise the keyboard.
    flushSync();
    if (lastFocus?.isConnected && !editor?.contains(lastFocus)) {
      lastFocus.focus({ preventScroll: true });
    } else {
      editor?.focus();
    }
    const motion = moveTo(parkOffset(), 0);
    void motion?.finished.then(
      () => motion.cancel(),
      () => {},
    );
  }

  function onBarPointerDown(event: PointerEvent) {
    if (!fullScreen || parked || parking || event.button !== 0) return;
    barPress = { pointerId: event.pointerId, startY: event.clientY };
    barDragging = false;
    barDragged = 0;
    barSamples = [{ y: event.clientY, time: event.timeStamp }];
  }

  function onBarPointerMove(event: PointerEvent) {
    if (barPress === null || event.pointerId !== barPress.pointerId) return;
    const moved = event.clientY - barPress.startY;
    if (!barDragging) {
      if (moved < -DRAG_SLOP) barPress = null;
      if (moved <= DRAG_SLOP) return;
      barDragging = true;
      topBar?.setPointerCapture(event.pointerId);
    }
    barDragged = Math.max(0, moved - DRAG_SLOP);
    if (form) form.style.transform = `translateY(${barDragged}px)`;
    barSamples = [
      ...barSamples.filter((sample) => event.timeStamp - sample.time < 100),
      { y: event.clientY, time: event.timeStamp },
    ];
  }

  function onBarPointerUp(event: PointerEvent) {
    if (barPress === null || event.pointerId !== barPress.pointerId) return;
    barPress = null;
    if (!barDragging) return;
    barDragging = false;
    if (topBar) swallowReleaseClick(topBar, RELEASE_CLICK_MS);
    const first = barSamples[0];
    const elapsed = first === undefined ? 0 : event.timeStamp - first.time;
    // px per second, down positive
    const velocity =
      first === undefined || elapsed <= 0
        ? 0
        : ((event.clientY - first.y) / elapsed) * 1000;
    const dragged = barDragged;
    if (event.type !== "pointercancel" && parksOnRelease(dragged, velocity)) {
      void park(dragged);
    } else {
      const motion = moveTo(dragged, 0);
      if (form) form.style.transform = "";
      void motion?.finished.then(
        () => motion.cancel(),
        () => {},
      );
    }
  }

  onMount(() => {
    if (variant === "inline" || composer.to.length > 0) {
      editor?.focus(true);
    }
  });

  function changed() {
    composer.changed();
  }

  function format(command: FormatCommand) {
    editor?.format(command);
  }

  // Read in files pasted, dropped or picked; Send waits until they are in, and one that can't be
  // read says so.
  async function addFiles(files: readonly File[], inline: boolean) {
    if (files.length === 0) return;
    const images: ComposeImage[] = [];
    const inserts: string[] = [];
    composer.loadingFiles += files.length;
    try {
      for (const file of files) {
        let data: Uint8Array;
        try {
          data = new Uint8Array(await file.arrayBuffer());
        } catch (error) {
          console.error("file read failed", error);
          composer.error = `Couldn't add ${file.name || "the file"}.`;
          continue;
        }
        const entry = {
          id: randomId(),
          filename: file.name || "image.png",
          mimeType: file.type || "application/octet-stream",
          data,
        };
        if (inline && file.type.startsWith("image/")) {
          const contentId = `${randomId()}@inbox`;
          images.push({ ...entry, contentId });
          inserts.push(imageMarkdown(entry.filename, contentId));
        } else {
          composer.attachments = [...composer.attachments, entry];
        }
      }
      if (images.length > 0) {
        composer.inlineImages = [...composer.inlineImages, ...images];
        if (editor) {
          editor.insert(`${inserts.join("\n")}\n`);
        } else {
          composer.markdown += `${inserts.join("\n")}\n`;
          composer.html = null;
          changed();
        }
      } else {
        changed();
      }
    } finally {
      composer.loadingFiles -= files.length;
    }
  }

  function removeAttachment(id: string) {
    composer.attachments = composer.attachments.filter(
      (file) => file.id !== id,
    );
    changed();
  }

  function check(): boolean {
    const snapshot = composer.snapshot();
    const built = hub.build(snapshot);
    const problem = sendProblem(snapshot, built.size) ?? built.problem;
    composer.error = problem;
    return problem === null;
  }

  function removeQuote() {
    composer.quote = null;
    quoteOpen = false;
    changed();
  }

  // send now; `done` marks a reply's thread done too.
  function send(done: boolean) {
    if (readOnly) return;
    if (composer.loadingFiles > 0) {
      composer.error = "Wait for the files to finish adding.";
      return;
    }
    if (check()) void hub.send(composer, done);
  }

  // The explicit choice to send unencrypted when this device can't encrypt; it sends at once.
  function sendPlain() {
    if (readOnly) return;
    composer.sendPlain = true;
    send(choices.primary.done);
  }

  // Submit (and the send shortcut) keeps a scheduled message's time rather than sending early.
  function submit() {
    if (readOnly) return;
    if (scheduled !== null) void hub.keepSchedule(composer);
    else send(choices.primary.done);
  }

  // the menu's other way to send (and its shortcut): Send & done, or plain Send when that's Send's.
  function sendOther() {
    if (readOnly || scheduled !== null || choices.other === null) return;
    menuOpen = false;
    send(choices.other.done);
  }

  function trackModifiers(event: KeyboardEvent) {
    chordHeld = isMacPlatform()
      ? event.metaKey && !event.ctrlKey
      : event.ctrlKey && !event.metaKey;
    shiftHeld = event.shiftKey;
  }

  function onKeydown(event: KeyboardEvent) {
    if (isCommandChord(event) && event.key === "Enter") {
      event.preventDefault();
      event.stopPropagation();
      if (event.shiftKey) sendOther();
      else submit();
      return;
    }
    // Enter in a one-line field would submit the form, which is Send.
    if (
      event.key === "Enter" &&
      (event.target as HTMLElement).tagName === "INPUT"
    ) {
      event.preventDefault();
      return;
    }
    if (event.key === "Escape" && !menuOpen) {
      event.preventDefault();
      event.stopPropagation();
      void hub.close(composer);
    }
  }

  function onEditorKeydown(event: KeyboardEvent) {
    if (isCommandChord(event) && !event.shiftKey && !event.altKey) {
      const command = (
        { b: "bold", i: "italic", k: "link" } as Record<string, FormatCommand>
      )[event.key.toLowerCase()];
      if (command) {
        event.preventDefault();
        format(command);
      }
    }
  }

  function onPaste(event: ClipboardEvent) {
    if (readOnly) return;
    const files = [...(event.clipboardData?.files ?? [])];
    if (files.length === 0) return;
    event.preventDefault();
    void addFiles(files, true);
  }

  function onDrop(event: DragEvent) {
    dragging = false;
    if (readOnly) return;
    const files = [...(event.dataTransfer?.files ?? [])];
    if (files.length === 0) return;
    event.preventDefault();
    // Images dropped on the text go in the body; anything else is attached.
    const onText = editor?.contains(event.target as Node | null) ?? false;
    void addFiles(files, onText);
  }

  const toolButton = iconButton("small");
  const row =
    "flex-none flex items-center gap-2 px-4 border-b border-separator text-[13px]";
</script>

{#snippet copyToggle()}
  {#if !composer.showCopies}
    <button
      type="button"
      onclick={() => {
        composer.showCopies = true;
      }}
      class="h-7 px-1.5 rounded-full text-[13px] text-text-secondary hover:bg-surface-hover shrink-0"
    >
      Cc Bcc
    </button>
  {/if}
{/snippet}

<svelte:window
  onkeydowncapture={trackModifiers}
  onkeyupcapture={trackModifiers}
  onblur={() => {
    chordHeld = false;
    shiftHeld = false;
  }}
/>

<!-- svelte-ignore a11y_no_noninteractive_element_interactions: keys and drops for the whole composer -->
<form
  bind:this={form}
  aria-label={variant === "floating" ? title : "Reply"}
  inert={parked}
  onfocusin={(event) => {
    const target = event.target;
    if (
      target instanceof HTMLInputElement ||
      target instanceof HTMLTextAreaElement ||
      (target instanceof HTMLElement && target.isContentEditable)
    ) {
      lastFocus = target;
    }
    focusWithin = true;
  }}
  onfocusout={(event) => {
    const next = event.relatedTarget;
    focusWithin = next instanceof Node && event.currentTarget.contains(next);
  }}
  onsubmit={(event) => {
    event.preventDefault();
    submit();
  }}
  onkeydown={onKeydown}
  ondragover={(event) => {
    if (!readOnly && event.dataTransfer?.types.includes("Files")) {
      event.preventDefault();
      dragging = true;
    }
  }}
  ondragleave={(event) => {
    if (event.currentTarget === event.target) dragging = false;
  }}
  ondrop={onDrop}
  class={[
    "flex flex-col bg-surface text-text",
    variant === "floating"
      ? [
          fullScreen
            ? "fixed z-40 inset-0 w-full h-dvh pt-[env(safe-area-inset-top)] pb-[env(safe-area-inset-bottom)] animate-rise"
            : "fixed z-30 right-6 bottom-6 rounded-raised border border-border shadow-dialog animate-rise max-w-[calc(100vw-48px)]",
          fullScreen
            ? ""
            : minimized
              ? "w-[360px]"
              : expanded
                ? "w-[min(860px,calc(100vw-48px))] h-[calc(100dvh-48px)]"
                : "w-[560px] h-[min(620px,calc(100dvh-48px))]",
        ]
      : "rounded-raised border border-accent shadow-[0_0_0_3px_var(--color-accent-soft)]",
    dragging && "ring-2 ring-focus",
    parked && "invisible",
  ]}
>
  {#if variant === "floating"}
    <!-- svelte-ignore a11y_no_static_element_interactions: the drag that parks it; Minimize does the same from the keyboard -->
    <div
      bind:this={topBar}
      onpointerdown={onBarPointerDown}
      onpointermove={onBarPointerMove}
      onpointerup={onBarPointerUp}
      onpointercancel={onBarPointerUp}
      class={[
        "flex-none flex items-center gap-1",
        fullScreen ? "h-14 px-1 touch-none select-none" : "h-12 pl-4 pr-2",
        !folded && "border-b border-separator",
      ]}
    >
      {#if fullScreen}
        <button
          type="button"
          aria-label="Back"
          title="Saves the draft"
          onclick={() => hub.close(composer)}
          class={iconButton("large")}
        >
          <ArrowLeft class="w-5 h-5" />
        </button>
      {/if}
      <h2 class="flex-1 min-w-0 truncate text-sm font-semibold">{title}</h2>
      {#if fullScreen}
        <span class="shrink-0 text-xs text-text-secondary" aria-live="polite">
          {statusText}
        </span>
        <button
          type="button"
          aria-label="Minimize"
          title="Minimize"
          onclick={() => void park()}
          class={iconButton("large")}
        >
          <ChevronDown class="w-5 h-5" />
        </button>
      {:else}
        <button
          type="button"
          aria-label={folded ? "Restore" : "Minimize"}
          onclick={() => {
            minimized = !minimized;
          }}
          class={toolButton}
        >
          <Minus class="w-[18px] h-[18px]" />
        </button>
        {#if !folded}
          <button
            type="button"
            aria-label={expanded ? "Shrink" : "Expand"}
            onclick={() => {
              expanded = !expanded;
            }}
            class={toolButton}
          >
            {#if expanded}
              <Minimize2 class="w-4 h-4" />
            {:else}
              <Maximize2 class="w-4 h-4" />
            {/if}
          </button>
        {/if}
        <button
          type="button"
          aria-label="Close (Esc)"
          title="Close  esc"
          onclick={() => hub.close(composer)}
          class={toolButton}
        >
          <X class="w-[18px] h-[18px]" />
        </button>
      {/if}
    </div>
  {/if}

  {#if !folded}
    <fieldset disabled={readOnly} class="contents">
      <div class={[row, "h-11 relative z-20"]}>
        <span class="w-11 shrink-0 text-text-secondary">From</span>
        <FromPicker
          bind:value={composer.from}
          onChange={changed}
          tone={variant === "floating" ? "accent" : "muted"}
        />
        {#if encryption.kind === "no-own-key"}
          <button
            type="button"
            onclick={openEncryptionSettings}
            class="ml-auto shrink-0 text-xs font-semibold text-accent-strong hover:underline"
          >
            Set up encryption
          </button>
        {/if}
      </div>

      <div class={[row, "py-2 flex-col items-stretch gap-1 relative z-10"]}>
        <RecipientField
          label="To"
          bind:mailboxes={composer.to}
          others={[...composer.cc, ...composer.bcc]}
          onChange={changed}
          focusFirst={variant === "floating" && composer.to.length === 0}
          trailing={copyToggle}
          {markOf}
        />
        {#if composer.showCopies}
          <RecipientField
            label="Cc"
            bind:mailboxes={composer.cc}
            others={[...composer.to, ...composer.bcc]}
            onChange={changed}
            {markOf}
          />
          <RecipientField
            label="Bcc"
            bind:mailboxes={composer.bcc}
            others={[...composer.to, ...composer.cc]}
            onChange={changed}
            {markOf}
          />
        {/if}
        {#if encryptionLine}
          <div
            class="ml-[52px] flex items-center gap-1.5 text-xs leading-[18px] text-text-secondary"
          >
            {#if encrypted}
              <Lock class="w-[13px] h-[13px]" aria-hidden="true" />
            {:else}
              <TriangleAlert
                class="w-[13px] h-[13px] text-snooze"
                aria-hidden="true"
              />
            {/if}
            {encryptionLine}
            {#if encryption.kind === "locked" && !composer.sendPlain}
              <button
                type="button"
                onclick={hub.requestUnlock}
                class="font-semibold text-accent-strong hover:underline"
              >
                Unlock
              </button>
              <button
                type="button"
                onclick={sendPlain}
                class="font-semibold text-accent-strong hover:underline"
              >
                Send without encryption
              </button>
            {:else if encryption.kind === "locked"}
              <button
                type="button"
                onclick={() => {
                  composer.sendPlain = false;
                }}
                class="font-semibold text-accent-strong hover:underline"
              >
                Encrypt instead
              </button>
            {/if}
          </div>
        {/if}
      </div>

      {#if showSubject}
        <div class={[row, "h-11"]}>
          <label
            for={`${composer.localId}-subject`}
            class="w-11 shrink-0 text-text-secondary"
            >Subject</label
          >
          <input
            id={`${composer.localId}-subject`}
            type="text"
            bind:value={composer.subject}
            oninput={changed}
            class="flex-1 min-w-0 bg-transparent text-sm font-medium outline-none"
          >
        </div>
      {/if}
    </fieldset>

    <div
      class={[
        "flex flex-col min-h-0",
        variant === "floating" ? "flex-1 overflow-y-auto" : "",
      ]}
    >
      <RichEditor
        bind:this={editor}
        bind:value={composer.markdown}
        bind:rendered={composer.html}
        images={imageUrls}
        readonly={readOnly}
        oninput={changed}
        onkeydown={onEditorKeydown}
        onpaste={onPaste}
        label={variant === "floating" ? "Message" : "Reply"}
        placeholder={variant === "inline" ? "Write a reply…" : ""}
        grow={variant === "inline"}
        class={variant === "floating"
          ? "flex-1 min-h-[160px]"
          : "min-h-[72px] max-h-[60vh]"}
      />
      {#if signatureHtml}
        <div
          class="rendered-markdown mx-4 mb-3 pt-2.5 border-t border-border w-fit min-w-[120px] text-sm text-text-secondary"
        >
          {@html signatureHtml}
        </div>
      {/if}
      {#if composer.quote !== null}
        <div class="mx-4 mb-3">
          <QuoteToggle bind:open={quoteOpen} />
          {#if quoteOpen}
            <div class="mt-2">
              <HtmlFrame html={quotedHtml} title="Quoted message" />
              {#if !readOnly}
                <button
                  type="button"
                  onclick={removeQuote}
                  class="mt-1 h-7 px-1.5 rounded-full text-[13px] text-text-secondary hover:bg-surface-hover hover:text-text"
                >
                  Remove quoted text
                </button>
              {/if}
            </div>
          {/if}
        </div>
      {/if}
    </div>

    {#if composer.attachments.length > 0}
      <fieldset
        disabled={readOnly}
        class="flex-none min-w-0 px-4 py-2 flex flex-wrap gap-2"
      >
        {#each composer.attachments as file (file.id)}
          <span
            class="h-10 flex items-center gap-2 pl-3 pr-1 rounded-full border border-border text-[13px]"
          >
            <FileIcon class="w-4 h-4 text-text-secondary" aria-hidden="true" />
            <span class="max-w-48 truncate font-medium">{file.filename}</span>
            <span class="text-text-secondary"
              >· {formatSize(file.data.byteLength)}</span
            >
            <button
              type="button"
              aria-label={`Remove ${file.filename}`}
              onclick={() => removeAttachment(file.id)}
              class={toolButton}
            >
              <X class="w-3.5 h-3.5" />
            </button>
          </span>
        {/each}
      </fieldset>
    {/if}

    {#if composer.error}
      <p
        role="alert"
        class="flex-none mx-4 mb-2 px-3 py-2 rounded-xl bg-danger-soft text-danger text-[13px]"
      >
        {composer.error}
      </p>
    {/if}

    {#if locked}
      <p
        role="status"
        class="flex-none mx-4 mb-2 px-3 py-2 flex items-center gap-2 rounded-xl bg-surface-muted text-[13px]"
      >
        <RefreshCw
          class="w-4 h-4 shrink-0 text-text-secondary"
          aria-hidden="true"
        />
        {#if retry}
          <span class="shrink-0">{retry.headline}</span>
          <span
            class="flex-1 min-w-0 truncate text-text-secondary"
            title={retry.reason}
            >{retry.reason}</span
          >
        {:else}
          <span class="flex-1">Sending… Cancel to change it.</span>
        {/if}
      </p>
    {:else if missing.length > 0}
      <p
        role="alert"
        class="flex-none mx-4 mb-2 px-3 py-2 flex items-center gap-2 rounded-xl bg-danger-soft text-danger text-[13px]"
      >
        <CircleAlert class="w-4 h-4 shrink-0" aria-hidden="true" />
        <span
          >Couldn't load {missing.join(", ")}. It can't change until
          {missing.length === 1 ? "it loads" : "they load"}, so the draft keeps
          {missing.length === 1 ? "it" : "them"}.</span
        >
      </p>
    {:else if scheduled !== null}
      <p
        class="flex-none mx-4 mb-2 px-3 py-2 flex items-center gap-2 rounded-xl bg-accent-soft text-[13px]"
      >
        <CalendarClock class="w-4 h-4 text-accent-strong" aria-hidden="true" />
        <span>
          Scheduled for
          <span class="font-semibold"
            >{formatWakeTime(scheduled.sendAt, Date.now())}</span
          >. Edits save to it.
        </span>
      </p>
    {:else if failure !== null}
      <p
        class="flex-none mx-4 mb-2 px-3 py-2 flex items-center gap-2 rounded-xl bg-danger-soft text-danger text-[13px]"
      >
        <CircleAlert class="w-4 h-4" aria-hidden="true" />
        <span>Couldn't send. {failure.message}</span>
      </p>
    {:else if blocked !== null}
      <p
        role="status"
        class="flex-none mx-4 mb-2 px-3 py-2 flex items-center gap-2 rounded-xl bg-surface-muted text-[13px]"
      >
        <Clock
          class="w-4 h-4 shrink-0 text-text-secondary"
          aria-hidden="true"
        />
        <span>Not sent yet. {blocked}. It goes by itself after that.</span>
      </p>
    {/if}

    {#if locked && outboxEntry !== null}
      <div
        class={[
          "relative flex-none flex items-center gap-2 px-3",
          variant === "floating"
            ? "h-[57px] max-sm:h-[65px] border-t border-separator"
            : "h-14 max-sm:h-16",
        ]}
      >
        <button
          type="button"
          onclick={() => outboxEntry && hub.cancelSend(outboxEntry)}
          title={retry?.mayHaveGone || outboxEntry.status === "sending"
            ? "It may have gone already"
            : undefined}
          class="h-9 px-3 shrink-0 rounded-full border border-border text-sm font-medium hover:bg-surface-hover transition-colors"
        >
          Cancel send
        </button>
        <span class="flex-1"></span>
      </div>
    {:else if missing.length > 0}
      <div
        class={[
          "relative flex-none flex items-center gap-2 px-3",
          variant === "floating"
            ? "h-[57px] max-sm:h-[65px] border-t border-separator"
            : "h-14 max-sm:h-16",
        ]}
      >
        <button
          type="button"
          onclick={() => void hub.retryFiles(composer)}
          disabled={composer.loadingFiles > 0}
          class="h-9 px-3 shrink-0 rounded-full border border-border text-sm font-medium hover:bg-surface-hover transition-colors disabled:opacity-60"
        >
          {composer.loadingFiles > 0 ? "Loading…" : "Try again"}
        </button>
        <button
          type="button"
          onclick={() => hub.discard(composer)}
          class="h-9 px-3 shrink-0 rounded-full border border-border text-sm font-medium hover:bg-surface-hover transition-colors"
        >
          Discard
        </button>
        <span class="flex-1"></span>
      </div>
    {:else}
      <div
        class={[
          "relative flex-none flex items-center gap-1 px-3",
          // A pixel more than Send needs, for the border, so Send sits 8px from the top and bottom.
          variant === "floating"
            ? "h-[57px] max-sm:h-[65px] border-t border-separator"
            : "h-14 max-sm:h-16",
        ]}
      >
        <div class="relative mr-2 flex">
          <button
            type="submit"
            aria-label={mark === null
              ? undefined
              : `${scheduled !== null ? "Keep schedule" : choices.primary.label}, ${warning === null ? "encrypted" : warning.replace("Not encrypted", "not encrypted")}`}
            title={warning ?? chordTitle(choices.primary.label, sendKeys)}
            aria-keyshortcuts={isMacPlatform() ? "Meta+Enter" : "Control+Enter"}
            class="h-10 max-sm:h-12 flex items-center gap-2 pl-5 pr-3 rounded-l-full bg-accent text-on-accent text-sm font-semibold hover:bg-accent-strong transition-colors"
          >
            {scheduled !== null ? "Keep schedule" : choices.primary.label}
            {#if mark === "lock"}
              <Lock class="w-4 h-4" aria-hidden="true" />
            {:else if mark === "warning"}
              <TriangleAlert class="w-4 h-4" aria-hidden="true" />
            {/if}
            {#if keyHints}
              <kbd class="font-sans text-[13px] font-medium opacity-75"
                >{sendKeys}</kbd
              >
            {/if}
          </button>
          <button
            type="button"
            aria-label={scheduled !== null
              ? "Change schedule"
              : choices.other !== null
                ? "More ways to send"
                : "Schedule send"}
            title={scheduled !== null
              ? "Change schedule"
              : choices.other !== null
                ? `${choices.other.label} or schedule`
                : "Schedule send"}
            aria-haspopup="menu"
            aria-expanded={menuOpen}
            onclick={() => {
              if (!menuOpen && !check()) return;
              menuOpen = !menuOpen;
            }}
            class="w-10 h-10 max-sm:w-12 max-sm:h-12 flex items-center justify-center pr-1 rounded-r-full border-l border-accent-strong bg-accent text-on-accent hover:bg-accent-strong transition-colors"
          >
            <ChevronDown class="w-4 h-4" />
          </button>
          {#if menuOpen}
            <SendMenu
              other={scheduled === null ? choices.other : null}
              otherKeys={keyHints && shiftHeld ? otherKeys : null}
              onOther={sendOther}
              markDone={scheduleDone}
              onMarkDone={(on) => {
                scheduleDoneChoice = on;
              }}
              onPick={(pick) => {
                menuOpen = false;
                void hub.schedule(
                  composer,
                  pick.sendAt,
                  pick.chosenAt,
                  pick.source,
                  pick.keyId,
                  pick.typed,
                  scheduleDone === true,
                );
              }}
              onClose={() => {
                menuOpen = false;
              }}
            />
          {:else if keyHints &&
            shiftHeld &&
            scheduled === null &&
            choices.other !== null}
            <!-- the menu's other way to send, with its shortcut, where the menu would open. -->
            <span
              aria-hidden="true"
              class="absolute left-0 bottom-full mb-2 h-8 px-3 flex items-center gap-3 rounded-full bg-surface-raised shadow-pop text-[13px] text-text whitespace-nowrap pointer-events-none"
            >
              {choices.other.label}
              <kbd class="font-sans text-text-secondary">{otherKeys}</kbd>
            </span>
          {/if}
        </div>
        {#if scheduled !== null}
          <button
            type="button"
            onclick={() => send(choices.primary.done)}
            class="h-9 mr-2 px-3 shrink-0 rounded-full border border-border text-sm font-medium hover:bg-surface-hover transition-colors"
          >
            Send now
          </button>
        {/if}
        <button
          type="button"
          aria-label={`Bold (${commandKey}B)`}
          title={chordTitle("Bold", `${commandKey}B`)}
          onclick={() => format("bold")}
          class={toolButton}
        >
          <Bold class="w-4 h-4" />
        </button>
        <button
          type="button"
          aria-label={`Italic (${commandKey}I)`}
          title={chordTitle("Italic", `${commandKey}I`)}
          onclick={() => format("italic")}
          class={toolButton}
        >
          <Italic class="w-4 h-4" />
        </button>
        <button
          type="button"
          aria-label={`Link (${commandKey}K)`}
          title={chordTitle("Link", `${commandKey}K`)}
          onclick={() => format("link")}
          class={toolButton}
        >
          <LinkIcon class="w-4 h-4" />
        </button>
        <div class="relative">
          <button
            type="button"
            aria-label="Add photos"
            title="Add photos"
            aria-haspopup="menu"
            aria-expanded={photoMenuOpen}
            onclick={() => {
              photoMenuOpen = !photoMenuOpen;
            }}
            class={toolButton}
          >
            <ImageIcon class="w-4 h-4" />
          </button>
          {#if photoMenuOpen}
            <MenuSheet
              label="Add photos"
              role="menu"
              padded
              prefer="above"
              onClose={() => {
                photoMenuOpen = false;
              }}
              onKey={(event) => {
                if (photoMenu) moveMenuFocus(event, photoMenu);
              }}
              anchored={(above) => [
                menuPanel,
                "absolute z-40 left-0 w-[232px]",
                menuSide(above),
              ]}
            >
              <div bind:this={photoMenu} class="contents">
                {#each [
                  { label: "Insert in message", icon: ImageIcon, inline: true },
                  { label: "Attach", icon: Paperclip, inline: false },
                ] as choice (choice.label)}
                  <button
                    type="button"
                    role="menuitem"
                    onclick={() => {
                      photoMenuOpen = false;
                      photosInline = choice.inline;
                      imagePicker?.click();
                    }}
                    class={menuItem}
                  >
                    <choice.icon class={menuIcon} aria-hidden="true" />
                    {choice.label}
                  </button>
                {/each}
              </div>
            </MenuSheet>
          {/if}
        </div>
        <button
          type="button"
          aria-label="Attach file"
          title="Attach file"
          onclick={() => filePicker?.click()}
          class={toolButton}
        >
          <Paperclip class="w-4 h-4" />
        </button>
        <input
          bind:this={imagePicker}
          type="file"
          accept="image/*"
          multiple
          hidden
          onchange={(event) => {
            const input = event.currentTarget;
            void addFiles([...(input.files ?? [])], photosInline);
            input.value = "";
          }}
        >
        <input
          bind:this={filePicker}
          type="file"
          multiple
          hidden
          onchange={(event) => {
            const input = event.currentTarget;
            void addFiles([...(input.files ?? [])], false);
            input.value = "";
          }}
        >
        <span class="flex-1"></span>
        {#if !fullScreen}
          <span
            class="min-w-0 text-xs text-text-secondary mr-1 truncate"
            aria-live="polite"
          >
            {statusText}
          </span>
        {/if}
        <button
          type="button"
          aria-label="Discard draft"
          title="Discard draft"
          onclick={() => hub.discard(composer)}
          class={toolButton}
        >
          <Trash2 class="w-4 h-4" />
        </button>
      </div>
    {/if}
  {/if}
</form>

{#if parked}
  <button
    bind:this={strip}
    type="button"
    aria-label={`Draft: ${stripTitle}`}
    title="Open the draft"
    onclick={openAgain}
    class="fixed z-[21] inset-x-0 bottom-0 h-[calc(3.5rem+env(safe-area-inset-bottom))] pb-[env(safe-area-inset-bottom)] px-safe-4 flex items-center gap-3 bg-surface border-t border-border shadow-[0_-6px_18px_-12px_rgb(0_0_0/0.35)] text-left animate-fade-in"
  >
    <PencilLine
      class="w-5 h-5 shrink-0 text-accent-strong"
      aria-hidden="true"
    />
    <span class="flex-1 min-w-0 truncate text-sm font-semibold"
      >{stripTitle}</span
    >
    <ChevronUp
      class="w-5 h-5 shrink-0 text-text-secondary"
      aria-hidden="true"
    />
  </button>
{/if}
