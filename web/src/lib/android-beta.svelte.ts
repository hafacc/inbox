import { DeviceSetting } from "./device-setting.svelte";

/** Whether this browser's user closed the prompt to join the Android beta. Saved on this device. */
class AndroidBetaDismissed extends DeviceSetting<boolean> {
  constructor() {
    super({
      key: "inbox:android-beta-dismissed",
      parse: (raw) => raw === "1",
      store: (dismissed) => (dismissed ? "1" : null),
    });
  }
}

/** The one record of whether the Android beta prompt was closed. */
export const androidBetaDismissed = new AndroidBetaDismissed();

/** The URL hash that opens the steps to join the beta; hafa.cc links to it. */
export const BETA_HASH = "#beta";

/** Whether the steps to join the Android beta are showing. */
export const betaSteps = $state({ open: false });

/** Show the steps to join the beta, in place of following a link to `BETA_HASH`. */
export function openBetaSteps(event: Event): void {
  event.preventDefault();
  betaSteps.open = true;
}

/** Whether this browser runs on Android; false while prerendering. */
export function onAndroid(): boolean {
  return (
    typeof navigator !== "undefined" && /Android/i.test(navigator.userAgent)
  );
}
