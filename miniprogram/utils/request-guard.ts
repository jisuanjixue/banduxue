import { ApiRequestError } from "../services/http";

// Monotonically sequenced async request guard preventing stale responses from
// overwriting newer UI state across rapid student, date, care-group, or class switches.
export class RequestGuard {
  private seq = 0;

  next(): number {
    this.seq += 1;
    return this.seq;
  }

  isCurrent(token: number): boolean {
    return this.seq === token;
  }

  invalidate(): void {
    this.seq += 1;
  }
}

export interface ScopedRunOptions<T> {
  getContextKey: () => string;
  task: () => Promise<T>;
  onStart?: () => void;
  onSuccess: (result: T) => void;
  onError?: (error: unknown) => void;
  onFinally?: () => void;
  keepPolling?: boolean;
}

export interface ScopedPollOptions<T> {
  getContextKey: () => string;
  intervalMs?: number;
  maxAttempts?: number;
  tick: (attempt: number) => Promise<T>;
  shouldContinue: (result: T) => boolean;
  onTick?: (result: T, attempt: number) => void;
  onComplete?: (result: T) => void;
  onError?: (error: unknown) => void;
  onTimeout?: () => void;
}

const DEFAULT_POLL_INTERVAL_MS = 1500;
const DEFAULT_POLL_MAX_ATTEMPTS = 15;

// Deep in-process async lifecycle controller bound to a Mini Program component instance.
// Uses independent run & poll sequences so:
// - Starting a `run()` automatically stops and invalidates any in-flight `poll()` timer/response.
// - Starting a `poll()` inside `run().onSuccess` never invalidates the enclosing `run().onFinally`.
// - Context changes (visible/studentId/date) or `dispose()` immediately drop all stale callbacks.
// - All polling loops are strictly bounded by `maxAttempts` with an explicit `onTimeout` callback.
export class ScopedAsyncController {
  private runSeq = 0;
  private pollSeq = 0;
  private pollTimer: ReturnType<typeof setTimeout> | undefined;

  async run<T>(options: ScopedRunOptions<T>): Promise<T | undefined> {
    const expectedKey = options.getContextKey();
    if (!expectedKey) {
      return undefined;
    }

    if (!options.keepPolling) {
      this.stopPolling();
    }

    this.runSeq += 1;
    const token = this.runSeq;
    options.onStart?.();

    try {
      const result = await options.task();
      if (!this.isRunCurrent(token, expectedKey, options.getContextKey)) {
        return undefined;
      }
      options.onSuccess(result);
      return result;
    } catch (error) {
      if (this.isRunCurrent(token, expectedKey, options.getContextKey)) {
        options.onError?.(error);
      }
      return undefined;
    } finally {
      if (this.isRunCurrent(token, expectedKey, options.getContextKey)) {
        options.onFinally?.();
      }
    }
  }

  poll<T>(options: ScopedPollOptions<T>): void {
    this.stopPolling();

    const expectedKey = options.getContextKey();
    if (!expectedKey) {
      return;
    }

    const intervalMs = options.intervalMs ?? DEFAULT_POLL_INTERVAL_MS;
    const maxAttempts = options.maxAttempts ?? DEFAULT_POLL_MAX_ATTEMPTS;
    const token = this.pollSeq;

    const scheduleAttempt = (attempt: number): void => {
      if (!this.isPollCurrent(token, expectedKey, options.getContextKey)) {
        return;
      }
      if (attempt >= maxAttempts) {
        this.clearTimerOnly();
        options.onTimeout?.();
        return;
      }

      this.pollTimer = setTimeout(async () => {
        this.pollTimer = undefined;
        if (!this.isPollCurrent(token, expectedKey, options.getContextKey)) {
          return;
        }

        try {
          const result = await options.tick(attempt);
          if (!this.isPollCurrent(token, expectedKey, options.getContextKey)) {
            return;
          }
          options.onTick?.(result, attempt);
          if (!this.isPollCurrent(token, expectedKey, options.getContextKey)) {
            return;
          }
          if (options.shouldContinue(result)) {
            scheduleAttempt(attempt + 1);
          } else {
            this.stopPolling();
            options.onComplete?.(result);
          }
        } catch (error) {
          if (this.isPollCurrent(token, expectedKey, options.getContextKey)) {
            this.stopPolling();
            options.onError?.(error);
          }
        }
      }, intervalMs);
    };

    scheduleAttempt(0);
  }

  stopPolling(): void {
    this.clearTimerOnly();
    this.pollSeq += 1;
  }

  dispose(): void {
    this.clearTimerOnly();
    this.runSeq += 1;
    this.pollSeq += 1;
  }

  private clearTimerOnly(): void {
    if (this.pollTimer !== undefined) {
      clearTimeout(this.pollTimer);
      this.pollTimer = undefined;
    }
  }

  private isRunCurrent(token: number, expectedKey: string, getContextKey: () => string): boolean {
    return this.runSeq === token && getContextKey() === expectedKey;
  }

  private isPollCurrent(token: number, expectedKey: string, getContextKey: () => string): boolean {
    return this.pollSeq === token && getContextKey() === expectedKey;
  }
}

export function getComponentRequestGuard(instance: unknown, key = "_requestGuard"): RequestGuard {
  const holder = instance as Record<string, RequestGuard | undefined>;
  if (!holder[key]) {
    holder[key] = new RequestGuard();
  }
  return holder[key]!;
}

export function getComponentAsyncController(
  instance: unknown,
  key = "_asyncController"
): ScopedAsyncController {
  const holder = instance as Record<string, ScopedAsyncController | undefined>;
  if (!holder[key]) {
    holder[key] = new ScopedAsyncController();
  }
  return holder[key]!;
}

export function formatApiError(error: unknown, fallback: string): string {
  if (error instanceof ApiRequestError && error.message) {
    return error.message;
  }
  return fallback;
}
