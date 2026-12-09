import { logger } from "firebase-functions/v2";
import { onSchedule } from "firebase-functions/v2/scheduler";
import {
  CLOUDFLARE_API_TOKEN,
  GOOGLE_CLIENT_SECRET,
  RESEND_API_KEY,
} from "./config.js";
import { renewGmailWatch } from "./gmail-changed.js";
import { syncPublishedKeys } from "./key-publish.js";
import { runJobs } from "./lib/run-jobs.js";
import { resumeResend } from "./outbox-send.js";
import { sweepStuck } from "./sweep.js";

/**
 * Every 30 minutes, runs {@link sweepStuck} and {@link resumeResend} side by side. One timer for
 * both keeps the Cloud Scheduler job count down; one failing doesn't stop the other, and the run
 * fails if either did.
 */
export const everyHalfHour = onSchedule(
  {
    schedule: "every 30 minutes",
    secrets: [GOOGLE_CLIENT_SECRET, CLOUDFLARE_API_TOKEN, RESEND_API_KEY],
    timeoutSeconds: 300,
  },
  () => runJobs({ sweepStuck, resumeResend }, logger),
);

/**
 * Daily at 04:00 UTC, runs {@link renewGmailWatch} and {@link syncPublishedKeys} side by side,
 * with the same failure handling as {@link everyHalfHour}.
 */
export const everyDay = onSchedule(
  {
    schedule: "every day 04:00",
    timeZone: "UTC",
    secrets: [GOOGLE_CLIENT_SECRET, CLOUDFLARE_API_TOKEN],
    timeoutSeconds: 540,
  },
  () => runJobs({ renewGmailWatch, syncPublishedKeys }, logger),
);
