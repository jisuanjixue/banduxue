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

export function getComponentRequestGuard(instance: unknown, key = "_requestGuard"): RequestGuard {
  const holder = instance as Record<string, RequestGuard | undefined>;
  if (!holder[key]) {
    holder[key] = new RequestGuard();
  }
  return holder[key]!;
}

export function formatApiError(error: unknown, fallback: string): string {
  if (error instanceof ApiRequestError && error.message) {
    return error.message;
  }
  return fallback;
}
