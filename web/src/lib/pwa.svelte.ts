import { createContext } from "svelte";
import { dev } from "$app/env";
import { resolve } from "$app/paths";
import { watchForUpdates } from "./sw-update";

/** The offline worker and its pending update. */
export class PwaState {
  #waiting = $state.raw<ServiceWorker | null>(null);
  #dismissed = $state.raw<ServiceWorker | null>(null);
  // The worker told to take over, so pressing Reload again doesn't reload twice.
  #applied: ServiceWorker | null = null;

  /** Whether a new version waits and its offer wasn't dismissed. */
  readonly updateReady = $derived(
    this.#waiting !== null && this.#waiting !== this.#dismissed,
  );

  constructor() {
    $effect(() => {
      if (dev) return;
      if (!("serviceWorker" in navigator)) return;
      return watchForUpdates(
        { serviceWorker: navigator.serviceWorker, document, window },
        `${resolve("/")}sw.js`,
        resolve("/"),
        (worker) => {
          this.#waiting = worker;
        },
      );
    });
  }

  /** Switch to the waiting version and reload. */
  applyUpdate = (): void => {
    const waiting = this.#waiting;
    if (!waiting || waiting === this.#applied) return;
    this.#applied = waiting;
    navigator.serviceWorker.addEventListener(
      "controllerchange",
      () => location.reload(),
      { once: true },
    );
    waiting.postMessage("skipWaiting");
  };

  /** Hide the update offer until the next version. */
  dismissUpdate = (): void => {
    this.#dismissed = this.#waiting;
  };
}

/** Context accessors for the one PwaState. */
export const [getPwaState, setPwaState] = createContext<PwaState>();
