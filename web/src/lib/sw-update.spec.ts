import { expect, test } from "bun:test";
import { UPDATE_CHECK_MS, type UpdatePage, watchForUpdates } from "./sw-update";

class FakeWorker extends EventTarget {
  state: ServiceWorkerState = "installing";
}

// A registration whose update() fetches whatever version `published` holds, as the browser would.
class FakeRegistration extends EventTarget {
  waiting: FakeWorker | null = null;
  installing: FakeWorker | null = null;
  updates = 0;
  published: FakeWorker | null = null;

  async update(): Promise<void> {
    this.updates += 1;
    const next = this.published;
    this.published = null;
    if (next) this.install(next);
  }

  install(worker: FakeWorker): void {
    this.installing = worker;
    this.dispatchEvent(new Event("updatefound"));
    const replaced = this.waiting;
    this.installing = null;
    this.waiting = worker;
    worker.state = "installed";
    worker.dispatchEvent(new Event("statechange"));
    if (replaced) {
      replaced.state = "redundant";
      replaced.dispatchEvent(new Event("statechange"));
    }
  }
}

function fakePage(registration: FakeRegistration, controlled = true) {
  const document = Object.assign(new EventTarget(), {
    visibilityState: "visible" as DocumentVisibilityState,
  });
  const timers = new Map<number, () => void>();
  let nextTimer = 1;
  const window = Object.assign(new EventTarget(), {
    setInterval: (callback: () => void, delay: number) => {
      expect(delay).toBe(UPDATE_CHECK_MS);
      timers.set(nextTimer, callback);
      return nextTimer++;
    },
    clearInterval: (id: number) => timers.delete(id),
  });
  const serviceWorker = {
    controller: controlled ? new FakeWorker() : null,
    register: async () => registration,
  };
  const page = { serviceWorker, document, window } as unknown as UpdatePage;
  const tick = () => {
    for (const callback of timers.values()) callback();
  };
  return { page, document, window, timers, tick };
}

function watch(registration: FakeRegistration, controlled = true) {
  const fake = fakePage(registration, controlled);
  const reported: (ServiceWorker | null)[] = [];
  const stop = watchForUpdates(fake.page, "/sw.js", "/", (worker) => {
    reported.push(worker);
  });
  return { ...fake, reported, stop };
}

const settle = () => new Promise((resolve) => setTimeout(resolve, 0));

test("a version already waiting is offered", async () => {
  const registration = new FakeRegistration();
  const waiting = new FakeWorker();
  waiting.state = "installed";
  registration.waiting = waiting;
  const { reported } = watch(registration);
  await settle();
  expect(reported.at(-1)).toBe(waiting as unknown as ServiceWorker);
});

test("a page left open on screen finds a new version on its own", async () => {
  const registration = new FakeRegistration();
  const { reported, tick } = watch(registration);
  await settle();
  expect(reported.at(-1)).toBeNull();
  const next = new FakeWorker();
  registration.published = next;
  tick();
  await settle();
  expect(registration.updates).toBe(1);
  expect(reported.at(-1)).toBe(next as unknown as ServiceWorker);
});

test("a hidden page waits until it's back on screen to check", async () => {
  const registration = new FakeRegistration();
  const { document, tick } = watch(registration);
  await settle();
  document.visibilityState = "hidden";
  tick();
  expect(registration.updates).toBe(0);
  document.visibilityState = "visible";
  document.dispatchEvent(new Event("visibilitychange"));
  expect(registration.updates).toBe(1);
});

test("coming back into focus checks", async () => {
  const registration = new FakeRegistration();
  const { window } = watch(registration);
  await settle();
  window.dispatchEvent(new Event("focus"));
  expect(registration.updates).toBe(1);
});

test("a newer version replacing the waiting one is the one offered", async () => {
  const registration = new FakeRegistration();
  const older = new FakeWorker();
  older.state = "installed";
  registration.waiting = older;
  const { reported, tick } = watch(registration);
  await settle();
  const newer = new FakeWorker();
  registration.published = newer;
  tick();
  await settle();
  expect(reported.at(-1)).toBe(newer as unknown as ServiceWorker);
});

test("the first install offers nothing", async () => {
  const registration = new FakeRegistration();
  const { reported } = watch(registration, false);
  await settle();
  registration.install(new FakeWorker());
  expect(reported.every((worker) => worker === null)).toBe(true);
});

test("stopping removes the timer and listeners", async () => {
  const registration = new FakeRegistration();
  const { document, timers, stop } = watch(registration);
  await settle();
  stop();
  expect(timers.size).toBe(0);
  document.dispatchEvent(new Event("visibilitychange"));
  expect(registration.updates).toBe(0);
});
