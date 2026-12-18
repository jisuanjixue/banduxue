// Unified TDesign feedback gateway (t-toast / t-message / t-dialog) with automatic
// fallback to native wx.showToast / wx.showModal whenever the active page or mount
// node is unavailable. Drives mounted nodes via selectComponent (matching
// tdesign-miniprogram 1.18.1 imperative helpers) so strict TypeScript and standalone
// Node unit tests require zero external runtime imports or tslib bundling.

export const FEEDBACK_SELECTORS = {
  toast: "#t-toast",
  message: "#t-message",
  dialog: "#t-dialog"
} as const;

// Strictly above overlay-sheet's top tier (500) so feedback is never occluded.
export const FEEDBACK_Z_INDEX = {
  dialog: 11500,
  toast: 12000,
  message: 15000
} as const;

const DEFAULT_TOAST_DURATION = 2000;
const DEFAULT_MESSAGE_DURATION = 3000;
const DEFAULT_NAV_TOTAL_HEIGHT = 64;
const PRIMARY_CONFIRM_COLOR = "#135D49";
const DESTRUCTIVE_CONFIRM_COLOR = "#C83E37";

const DIALOG_DEFAULTS: Record<string, unknown> = {
  actions: [],
  buttonLayout: "horizontal",
  cancelBtn: null,
  closeBtn: false,
  closeOnOverlayClick: false,
  confirmBtn: null,
  content: "",
  preventScrollThrough: true,
  showOverlay: true,
  title: "",
  visible: false
};

export type ToastTheme = "none" | "success" | "warning" | "error" | "loading";
export type MessageTheme = "info" | "success" | "warning" | "error";

interface FeedbackContext {
  selectComponent?: (selector: string) => unknown;
}

interface FeedbackPageInstance extends FeedbackContext {
  $$basePage?: FeedbackContext;
}

interface FeedbackAppLike {
  globalData?: {
    statusBarHeight?: number;
    navBarHeight?: number;
  };
}

interface ToastNode {
  show?: (options: Record<string, unknown>) => void;
}

interface MessageNode {
  setMessage?: (options: Record<string, unknown>, theme: MessageTheme) => void;
  hide?: () => void;
}

interface DialogNode {
  properties?: Record<string, unknown>;
  setData?: (data: Record<string, unknown>) => void;
  _onConfirm?: (payload?: unknown) => void;
  _onCancel?: (payload?: unknown) => void;
}

interface NativeWxFeedback {
  showToast?: (options: {
    title: string;
    icon?: "success" | "error" | "loading" | "none";
    duration?: number;
    mask?: boolean;
  }) => void;
  showModal?: (options: {
    title?: string;
    content?: string;
    confirmText?: string;
    cancelText?: string;
    confirmColor?: string;
    showCancel?: boolean;
    success?: (res: { confirm?: boolean; cancel?: boolean }) => void;
    fail?: () => void;
  }) => void;
}

export interface FeedbackRuntime {
  getCurrentPages: () => FeedbackPageInstance[];
  getApp: () => FeedbackAppLike | undefined;
  getWx: () => NativeWxFeedback | undefined;
}

export interface ToastOptions {
  message: string;
  theme?: ToastTheme;
  duration?: number;
  icon?: string;
  placement?: "top" | "middle" | "bottom";
  direction?: "row" | "column";
  preventScrollThrough?: boolean;
  close?: () => void;
  context?: FeedbackContext;
}

export interface MessageOptions {
  content: string;
  theme?: MessageTheme;
  duration?: number;
  single?: boolean;
  closeBtn?: boolean;
  align?: "left" | "center";
  icon?: boolean | string;
  offset?: [string | number, string | number];
  zIndex?: number;
  context?: FeedbackContext;
}

export interface ConfirmOptions {
  title: string;
  content: string;
  confirmText?: string;
  cancelText?: string;
  destructive?: boolean;
  closeOnOverlayClick?: boolean;
  zIndex?: number;
  context?: FeedbackContext;
}

export interface FeedbackGateway {
  showToast: (options: string | ToastOptions) => void;
  queueToast: (options: string | ToastOptions) => void;
  flushPendingToast: () => boolean;
  showMessage: (options: string | MessageOptions) => void;
  showConfirm: (options: ConfirmOptions) => Promise<boolean>;
}

function getDefaultCurrentPages(): FeedbackPageInstance[] {
  if (typeof getCurrentPages !== "function") {
    return [];
  }
  try {
    const pages = getCurrentPages();
    return Array.isArray(pages) ? (pages as unknown as FeedbackPageInstance[]) : [];
  } catch {
    return [];
  }
}

function getDefaultApp(): FeedbackAppLike | undefined {
  if (typeof getApp !== "function") {
    return undefined;
  }
  try {
    return getApp() as unknown as FeedbackAppLike;
  } catch {
    return undefined;
  }
}

function getDefaultWx(): NativeWxFeedback | undefined {
  if (typeof wx === "undefined" || !wx) {
    return undefined;
  }
  return {
    showToast:
      typeof wx.showToast === "function"
        ? (opts) => {
            wx.showToast(opts);
          }
        : undefined,
    showModal:
      typeof wx.showModal === "function"
        ? (opts) => {
            wx.showModal({
              title: opts.title,
              content: opts.content,
              confirmText: opts.confirmText,
              cancelText: opts.cancelText,
              confirmColor: opts.confirmColor,
              showCancel: opts.showCancel,
              success: (res) => {
                opts.success?.({ confirm: res.confirm, cancel: res.cancel });
              },
              fail: () => {
                opts.fail?.();
              }
            });
          }
        : undefined
  };
}

function mapToastThemeToWxIcon(theme?: ToastTheme): "success" | "error" | "loading" | "none" {
  if (theme === "success" || theme === "error" || theme === "loading") {
    return theme;
  }
  return "none";
}

function safeSelect(ctx: FeedbackContext | undefined, selector: string): unknown {
  if (!ctx || typeof ctx.selectComponent !== "function") {
    return null;
  }
  try {
    return ctx.selectComponent(selector) || null;
  } catch {
    return null;
  }
}

function resolveMessageTopOffset(getAppFn: () => FeedbackAppLike | undefined): string {
  try {
    const app = getAppFn();
    const statusBar = app?.globalData?.statusBarHeight;
    const navBar = app?.globalData?.navBarHeight;
    if (typeof statusBar === "number" && typeof navBar === "number") {
      return `${Math.round(statusBar + navBar + 8)}px`;
    }
  } catch {
    // Fall back to default custom navbar height during early bootstrap.
  }
  return `${DEFAULT_NAV_TOTAL_HEIGHT + 8}px`;
}

function showNativeToast(
  runtime: FeedbackRuntime,
  title: string,
  icon: "success" | "error" | "loading" | "none",
  duration: number,
  mask: boolean
): void {
  try {
    const wxApi = runtime.getWx();
    if (wxApi && typeof wxApi.showToast === "function") {
      wxApi.showToast({ title, icon, duration, mask });
    }
  } catch {
    // Never propagate unhandled errors from feedback fallback.
  }
}

function showNativeConfirm(
  runtime: FeedbackRuntime,
  opts: ConfirmOptions,
  confirmText: string,
  cancelText: string,
  destructive: boolean
): Promise<boolean> {
  return new Promise<boolean>((resolve) => {
    let wxApi: NativeWxFeedback | undefined;
    try {
      wxApi = runtime.getWx();
    } catch {
      resolve(false);
      return;
    }
    if (!wxApi || typeof wxApi.showModal !== "function") {
      resolve(false);
      return;
    }
    let settled = false;
    const finish = (confirmed: boolean): void => {
      if (settled) {
        return;
      }
      settled = true;
      resolve(confirmed);
    };
    try {
      wxApi.showModal({
        title: opts.title,
        content: opts.content,
        confirmText,
        cancelText,
        confirmColor: destructive ? DESTRUCTIVE_CONFIRM_COLOR : PRIMARY_CONFIRM_COLOR,
        showCancel: true,
        success: (res) => finish(Boolean(res && res.confirm)),
        fail: () => finish(false)
      });
    } catch {
      finish(false);
    }
  });
}

export function createFeedbackGateway(runtimeOverrides?: Partial<FeedbackRuntime>): FeedbackGateway {
  const runtime: FeedbackRuntime = {
    getCurrentPages: runtimeOverrides?.getCurrentPages ?? getDefaultCurrentPages,
    getApp: runtimeOverrides?.getApp ?? getDefaultApp,
    getWx: runtimeOverrides?.getWx ?? getDefaultWx
  };

  // In-memory slot surviving wx.reLaunch within the same AppService runtime
  // (t-toast hides itself on outgoing pageLifetimes.hide).
  let pendingToast: string | ToastOptions | null = null;

  function resolveTargetNode<T>(selector: string, explicitContext?: FeedbackContext): T | null {
    const fromExplicit = safeSelect(explicitContext, selector);
    if (fromExplicit) {
      return fromExplicit as T;
    }
    let pages: FeedbackPageInstance[] = [];
    try {
      pages = runtime.getCurrentPages();
    } catch {
      return null;
    }
    if (!Array.isArray(pages) || pages.length === 0) {
      return null;
    }
    const activePage = pages[pages.length - 1];
    if (!activePage) {
      return null;
    }
    // Match TDesign getInstance: prefer $$basePage when present (e.g. plugin/custom wrappers).
    const host = activePage.$$basePage || activePage;
    const fromPage = safeSelect(host, selector);
    return fromPage ? (fromPage as T) : null;
  }

  function showToast(input: string | ToastOptions): void {
    const opts: ToastOptions = typeof input === "string" ? { message: input } : input;
    const duration = typeof opts.duration === "number" ? opts.duration : DEFAULT_TOAST_DURATION;
    const toastNode = resolveTargetNode<ToastNode>(FEEDBACK_SELECTORS.toast, opts.context);

    if (toastNode && typeof toastNode.show === "function") {
      // Omit theme/icon on plain text toasts to avoid requesting TDesign CDN icon fonts.
      const payload: Record<string, unknown> = {
        message: opts.message,
        duration
      };
      if (opts.theme && opts.theme !== "none") {
        payload.theme = opts.theme;
      }
      if (opts.icon) {
        payload.icon = opts.icon;
      }
      if (opts.placement) {
        payload.placement = opts.placement;
      }
      if (opts.direction) {
        payload.direction = opts.direction;
      }
      if (typeof opts.preventScrollThrough === "boolean") {
        payload.preventScrollThrough = opts.preventScrollThrough;
      }
      if (typeof opts.close === "function") {
        payload.close = opts.close;
      }
      try {
        toastNode.show(payload);
        return;
      } catch {
        // Fall through to native wx.showToast if the mounted node throws.
      }
    }

    showNativeToast(
      runtime,
      opts.message,
      mapToastThemeToWxIcon(opts.theme),
      duration,
      Boolean(opts.preventScrollThrough)
    );
  }

  function queueToast(input: string | ToastOptions): void {
    pendingToast = input;
  }

  function flushPendingToast(): boolean {
    if (pendingToast === null) {
      return false;
    }
    const next = pendingToast;
    pendingToast = null;
    showToast(next);
    return true;
  }

  function showMessage(input: string | MessageOptions): void {
    const opts: MessageOptions = typeof input === "string" ? { content: input } : input;
    const theme: MessageTheme = opts.theme || "info";
    const duration = typeof opts.duration === "number" ? opts.duration : DEFAULT_MESSAGE_DURATION;
    const zIndex = typeof opts.zIndex === "number" ? opts.zIndex : FEEDBACK_Z_INDEX.message;
    // Explicit units: message-item.js converts offset[0] via unitConvert (px kept),
    // while message-item.wxs appends "rpx" to bare numbers for offset[1].
    const offset: [string | number, string | number] = opts.offset || [
      resolveMessageTopOffset(runtime.getApp),
      "28rpx"
    ];
    const messageNode = resolveTargetNode<MessageNode>(FEEDBACK_SELECTORS.message, opts.context);

    if (messageNode && typeof messageNode.setMessage === "function") {
      const payload: Record<string, unknown> = {
        content: opts.content,
        duration,
        single: typeof opts.single === "boolean" ? opts.single : true,
        offset,
        zIndex
      };
      if (typeof opts.closeBtn === "boolean") {
        payload.closeBtn = opts.closeBtn;
      }
      if (opts.align) {
        payload.align = opts.align;
      }
      if (opts.icon !== undefined) {
        payload.icon = opts.icon;
      }
      try {
        messageNode.setMessage(payload, theme);
        return;
      } catch {
        // Fall through to native wx.showToast if the mounted node throws.
      }
    }

    showNativeToast(
      runtime,
      opts.content,
      mapToastThemeToWxIcon(theme === "info" ? "none" : theme),
      duration,
      false
    );
  }

  function showConfirm(opts: ConfirmOptions): Promise<boolean> {
    const confirmText = opts.confirmText || "确定";
    const cancelText = opts.cancelText || "取消";
    const destructive = Boolean(opts.destructive);
    const zIndex = typeof opts.zIndex === "number" ? opts.zIndex : FEEDBACK_Z_INDEX.dialog;
    const dialogNode = resolveTargetNode<DialogNode>(FEEDBACK_SELECTORS.dialog, opts.context);

    if (dialogNode && typeof dialogNode.setData === "function") {
      const setData = dialogNode.setData;
      return new Promise<boolean>((resolve) => {
        let settled = false;
        const finish = (confirmed: boolean): void => {
          if (settled) {
            return;
          }
          settled = true;
          if (dialogNode._onConfirm === handleConfirm) {
            dialogNode._onConfirm = undefined;
          }
          if (dialogNode._onCancel === handleCancel) {
            dialogNode._onCancel = undefined;
          }
          resolve(confirmed);
        };
        const handleConfirm = (): void => finish(true);
        const handleCancel = (): void => finish(false);

        // Safely settle an earlier unclosed confirm so callers never hang on overlap.
        const previousCancel = dialogNode._onCancel;
        if (typeof previousCancel === "function") {
          try {
            previousCancel({ trigger: "superseded" });
          } catch {
            // Ignore errors from superseded handler.
          }
        }

        dialogNode._onConfirm = handleConfirm;
        dialogNode._onCancel = handleCancel;

        try {
          setData.call(dialogNode, {
            ...DIALOG_DEFAULTS,
            ...(dialogNode.properties || {}),
            title: opts.title,
            content: opts.content,
            confirmBtn: {
              content: confirmText,
              variant: "text",
              theme: destructive ? "danger" : "primary"
            },
            cancelBtn: {
              content: cancelText,
              variant: "text"
            },
            closeOnOverlayClick: Boolean(opts.closeOnOverlayClick),
            preventScrollThrough: true,
            showOverlay: true,
            zIndex,
            overlayProps: { zIndex: zIndex - 1 },
            visible: true
          });
        } catch {
          if (dialogNode._onConfirm === handleConfirm) {
            dialogNode._onConfirm = undefined;
          }
          if (dialogNode._onCancel === handleCancel) {
            dialogNode._onCancel = undefined;
          }
          settled = true;
          showNativeConfirm(runtime, opts, confirmText, cancelText, destructive).then(resolve);
        }
      });
    }

    return showNativeConfirm(runtime, opts, confirmText, cancelText, destructive);
  }

  return {
    showToast,
    queueToast,
    flushPendingToast,
    showMessage,
    showConfirm
  };
}

const defaultGateway = createFeedbackGateway();

export function showToast(options: string | ToastOptions): void {
  defaultGateway.showToast(options);
}

export function queueToast(options: string | ToastOptions): void {
  defaultGateway.queueToast(options);
}

export function flushPendingToast(): boolean {
  return defaultGateway.flushPendingToast();
}

export function showMessage(options: string | MessageOptions): void {
  defaultGateway.showMessage(options);
}

export function showConfirm(options: ConfirmOptions): Promise<boolean> {
  return defaultGateway.showConfirm(options);
}
