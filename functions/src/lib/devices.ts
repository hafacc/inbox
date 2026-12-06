/** A doc of `users/{uid}/devices`: the device's push token (the doc's id) and its stored fields. */
export interface DeviceDoc {
  /** the device's FCM token */
  token: string;
  /** the doc's fields: `platform` ("android", "ios" or "web") and, for latr's phones, `app` */
  data: { platform?: unknown; app?: unknown };
}

/** The `app` latr's phones register under: they share the account for todo snooze pings only. */
export const LATR_APP = "latr";

/**
 * The tokens of `devices` that run inbox's apps, leaving out latr's phones, which must get no mail,
 * mail notifications' clears or thread snooze pings. A device with no `app` is inbox's.
 */
export function inboxTokens(devices: readonly DeviceDoc[]): string[] {
  return devices
    .filter((device) => device.data.app !== LATR_APP)
    .map((device) => device.token);
}

/** The device docs of a read of `users/{uid}/devices`. */
export function deviceDocs(found: {
  docs: readonly { id: string; data(): DeviceDoc["data"] }[];
}): DeviceDoc[] {
  return found.docs.map((entry) => ({ token: entry.id, data: entry.data() }));
}
