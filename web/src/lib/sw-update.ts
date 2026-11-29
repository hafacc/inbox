/** How often an open, visible app asks whether a new version is out. */
export const UPDATE_CHECK_MS = 10 * 60 * 1000;

/** The parts of the page that watchForUpdates uses. */
export interface UpdatePage {
  /** The page's service worker container. */
  serviceWorker: ServiceWorkerContainer;
  /** The page's document, for whether it's on screen. */
  document: Pick<
    Document,
    "visibilityState" | "addEventListener" | "removeEventListener"
  >;
  /** The page's window, for focus and the timer. */
  window: Pick<
    Window,
    "addEventListener" | "removeEventListener" | "setInterval" | "clearInterval"
  >;
}

/**
 * Register the offline worker and report the new version waiting to take over, or null when none waits.
 *
 * It asks for a new version when the page comes back on screen or into focus, and every
 * UPDATE_CHECK_MS while it stays on screen. Returns a function that stops watching.
 */
export function watchForUpdates(
  page: UpdatePage,
  script: string,
  scope: string,
  onWaiting: (worker: ServiceWorker | null) => void,
): () => void {
  const { serviceWorker, document, window } = page;
  let registration: ServiceWorkerRegistration | null = null;
  let stopped = false;

  // The registration's waiting worker is current whenever any worker's state changes, including when
  // a newer one replaces it. Without a controller this is the first install, which needs no reload.
  const report = () => {
    if (stopped || registration === null) return;
    onWaiting(serviceWorker.controller ? registration.waiting : null);
  };
  const follow = (worker: ServiceWorker | null) => {
    worker?.addEventListener("statechange", report);
  };
  const check = () => {
    if (document.visibilityState !== "visible") return;
    // Offline, or the server is down: the next check tries again.
    registration?.update().catch(() => {});
  };

  serviceWorker
    .register(script, { scope })
    .then((found) => {
      registration = found;
      follow(found.waiting);
      follow(found.installing);
      found.addEventListener("updatefound", () => {
        follow(found.installing);
        report();
      });
      report();
    })
    .catch((error) => console.error(error));
  document.addEventListener("visibilitychange", check);
  window.addEventListener("focus", check);
  const timer = window.setInterval(check, UPDATE_CHECK_MS);
  return () => {
    stopped = true;
    document.removeEventListener("visibilitychange", check);
    window.removeEventListener("focus", check);
    window.clearInterval(timer);
  };
}
