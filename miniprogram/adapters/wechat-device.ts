// Unified WeChat device/runtime seam (True External dependency).
// Isolates native wx.* hardware & media callbacks behind a never-rejecting,
// strictly-typed interface so Components stay thin and headless modules/*-flow.ts
// state machines can declare narrow Pick<WechatDevicePort, ...> ports for Node tests.
//
// Deliberately excludes HTTP (services/http.ts), Session/Storage (services/session.ts),
// Feedback UI (utils/feedback.ts), and Page routing (wx.navigateTo / wx.reLaunch).

type TimerHandle = ReturnType<typeof setInterval>;

export interface SelectorQueryOwner {
  createSelectorQuery(): WechatMiniprogram.SelectorQuery;
}

export interface PickImageOptions {
  sourceType?: ReadonlyArray<"camera" | "album">;
  compressed?: boolean;
}

export type PickImageOutcome =
  | { status: "picked"; filePath: string; size?: number }
  | { status: "cancelled" }
  | { status: "permission_denied" }
  | { status: "failed"; message: string; rawErrMsg?: string };

export type PreviewImagesOutcome =
  | { status: "opened"; count: number }
  | { status: "empty" }
  | { status: "failed"; message: string; rawErrMsg?: string };

export interface VoiceRecordOptions {
  maxDurationMs?: number;
  format?: "mp3" | "aac" | "wav";
  stopTimeoutMs?: number;
  onTick?: (elapsedSeconds: number) => void;
}

export type VoiceRecordOutcome =
  | { status: "recorded"; filePath: string; durationMs: number }
  | { status: "cancelled" }
  | { status: "permission_denied" }
  | { status: "failed"; message: string; rawErrMsg?: string };

export interface VoiceRecordingSession {
  // Resolves exactly once and never rejects.
  readonly result: Promise<VoiceRecordOutcome>;
  // Gracefully ends recording so result resolves to "recorded" (idempotent).
  stop(): void;
  // Aborts recording, clears timer immediately, and settles as "cancelled" (idempotent).
  cancel(): void;
}

export interface OpenRemoteDocumentOptions {
  url: string | null | undefined;
  fileType?: "pdf" | "doc" | "docx" | "xls" | "xlsx" | "ppt" | "pptx";
  showMenu?: boolean;
}

export type OpenRemoteDocumentOutcome =
  | { status: "opened"; tempFilePath: string }
  | { status: "invalid_url" }
  | { status: "download_failed"; statusCode?: number; message: string; rawErrMsg?: string }
  | { status: "open_failed"; message: string; rawErrMsg?: string };

export type ExportCanvasImageOptions = (
  | {
      component: SelectorQueryOwner;
      selector: string;
    }
  | {
      canvas: unknown;
    }
) & {
  destWidth: number;
  destHeight: number;
  fileType?: "png" | "jpg";
  quality?: number;
};

export type ExportCanvasImageOutcome =
  | { status: "exported"; filePath: string }
  | { status: "canvas_not_ready"; message: string }
  | { status: "failed"; message: string; rawErrMsg?: string };

export type SaveImageToAlbumOutcome =
  | { status: "saved" }
  | { status: "cancelled" }
  | { status: "permission_denied" }
  | { status: "failed"; message: string; rawErrMsg?: string };

export type OpenSettingsOutcome =
  | { status: "closed"; authSetting: Record<string, boolean> }
  | { status: "failed"; message: string; rawErrMsg?: string };

export type ShareImageOutcome =
  | { status: "shared" }
  | { status: "cancelled" }
  | { status: "fallback_required"; reason: "unsupported" | "failed"; rawErrMsg?: string };

export interface ScanCodeOptions {
  onlyFromCamera?: boolean;
}

export type ScanCodeOutcome =
  | { status: "scanned"; raw: string; normalized: string }
  | { status: "empty" }
  | { status: "cancelled" }
  | { status: "permission_denied" }
  | { status: "failed"; message: string; rawErrMsg?: string };

export type PhoneCallOutcome =
  | { status: "called" }
  | { status: "invalid_number" }
  | { status: "cancelled" }
  | { status: "failed"; message: string; rawErrMsg?: string };

export interface ActionSheetOptions {
  alertText?: string;
  itemColor?: string;
}

export type ChooseActionOutcome<T> =
  | { status: "selected"; item: T; index: number }
  | { status: "cancelled" }
  | { status: "failed"; message: string; rawErrMsg?: string };

export type CopyTextOutcome =
  | { status: "copied" }
  | { status: "empty" }
  | { status: "failed"; message: string; rawErrMsg?: string };

export interface ScrollToOptions {
  selector?: string;
  scrollTop?: number;
  durationMs?: number;
}

export type ScrollOutcome =
  | { status: "scrolled" }
  | { status: "failed"; message: string; rawErrMsg?: string };

export interface WechatDevicePort {
  pickImage(options?: PickImageOptions): Promise<PickImageOutcome>;
  previewImages(
    source: string | null | undefined | ReadonlyArray<string | null | undefined>,
    current?: string | null
  ): Promise<PreviewImagesOutcome>;
  startVoiceRecording(options?: VoiceRecordOptions): VoiceRecordingSession;
  openRemoteDocument(options: OpenRemoteDocumentOptions): Promise<OpenRemoteDocumentOutcome>;
  exportCanvasImage(options: ExportCanvasImageOptions): Promise<ExportCanvasImageOutcome>;
  saveImageToAlbum(filePath: string): Promise<SaveImageToAlbumOutcome>;
  openSettings(): Promise<OpenSettingsOutcome>;
  shareImageFile(filePath: string): Promise<ShareImageOutcome>;
  scanCode(options?: ScanCodeOptions): Promise<ScanCodeOutcome>;
  makePhoneCall(phoneNumber: string | null | undefined): Promise<PhoneCallOutcome>;
  chooseAction<T extends { label: string }>(
    items: ReadonlyArray<T>,
    options?: ActionSheetOptions
  ): Promise<ChooseActionOutcome<T>>;
  copyText(text: string | null | undefined): Promise<CopyTextOutcome>;
  scrollTo(target: string | ScrollToOptions): Promise<ScrollOutcome>;
}

export interface WechatDeviceRuntime {
  getWx: () => Partial<WechatMiniprogram.Wx> | undefined;
  setInterval: (fn: () => void, ms: number) => TimerHandle;
  clearInterval: (handle: TimerHandle) => void;
  setTimeout: (fn: () => void, ms: number) => TimerHandle;
  clearTimeout: (handle: TimerHandle) => void;
}

const DEFAULT_VOICE_DURATION_MS = 15000;
const DEFAULT_VOICE_STOP_TIMEOUT_MS = 3000;
const DEFAULT_SCROLL_DURATION_MS = 300;
const MAX_ACTION_SHEET_ITEMS = 6;

function getDefaultWx(): Partial<WechatMiniprogram.Wx> | undefined {
  if (typeof wx === "undefined" || !wx) {
    return undefined;
  }
  return wx;
}

function extractErrMsg(error: unknown): string {
  if (!error) {
    return "";
  }
  if (typeof error === "string") {
    return error;
  }
  if (typeof error === "object" && "errMsg" in error) {
    const raw = (error as { errMsg?: unknown }).errMsg;
    return typeof raw === "string" ? raw : "";
  }
  if (error instanceof Error) {
    return error.message;
  }
  return "";
}

function classifyWxError(errMsg: string): "cancelled" | "permission_denied" | "failed" {
  const normalized = errMsg.toLowerCase();
  if (normalized.includes("cancel")) {
    return "cancelled";
  }
  if (
    normalized.includes("auth deny") ||
    normalized.includes("authorize") ||
    normalized.includes("permission")
  ) {
    return "permission_denied";
  }
  return "failed";
}

function resolveCanvasNode(options: ExportCanvasImageOptions): Promise<unknown | null> {
  if ("canvas" in options) {
    return Promise.resolve(options.canvas || null);
  }
  return new Promise<unknown | null>((resolve) => {
    try {
      const query = options.component.createSelectorQuery();
      query
        .select(options.selector)
        .fields({ node: true })
        .exec((res) => {
          resolve(res?.[0]?.node || null);
        });
    } catch {
      resolve(null);
    }
  });
}

export function createWechatDeviceAdapter(
  runtimeOverrides?: Partial<WechatDeviceRuntime>
): WechatDevicePort {
  const runtime: WechatDeviceRuntime = {
    getWx: runtimeOverrides?.getWx ?? getDefaultWx,
    setInterval: runtimeOverrides?.setInterval ?? ((fn, ms) => setInterval(fn, ms)),
    clearInterval: runtimeOverrides?.clearInterval ?? ((handle) => clearInterval(handle)),
    setTimeout: runtimeOverrides?.setTimeout ?? ((fn, ms) => setTimeout(fn, ms)),
    clearTimeout: runtimeOverrides?.clearTimeout ?? ((handle) => clearTimeout(handle))
  };

  // WeChat exposes a single process-wide RecorderManager; track generation and active
  // session so starting a new recording cleanly cancels any superseded session.
  let recorderGeneration = 0;
  let activeVoiceSession: VoiceRecordingSession | null = null;

  function pickImage(options?: PickImageOptions): Promise<PickImageOutcome> {
    const wxApi = runtime.getWx();
    if (!wxApi || typeof wxApi.chooseMedia !== "function") {
      return Promise.resolve({ status: "failed", message: "当前环境不支持选择图片" });
    }

    const sourceType: Array<"camera" | "album"> =
      options?.sourceType && options.sourceType.length > 0
        ? [...options.sourceType]
        : ["camera", "album"];
    const sizeType: Array<"compressed" | "original"> = [
      options?.compressed === false ? "original" : "compressed"
    ];

    return new Promise<PickImageOutcome>((resolve) => {
      let settled = false;
      const finish = (outcome: PickImageOutcome): void => {
        if (settled) {
          return;
        }
        settled = true;
        resolve(outcome);
      };

      try {
        wxApi.chooseMedia!({
          count: 1,
          mediaType: ["image"],
          sourceType,
          sizeType,
          success: (res) => {
            const first = res.tempFiles?.[0];
            if (!first?.tempFilePath) {
              finish({ status: "cancelled" });
              return;
            }
            finish({ status: "picked", filePath: first.tempFilePath, size: first.size });
          },
          fail: (err) => {
            const rawErrMsg = extractErrMsg(err);
            const kind = classifyWxError(rawErrMsg);
            if (kind === "cancelled") {
              finish({ status: "cancelled" });
            } else if (kind === "permission_denied") {
              finish({ status: "permission_denied" });
            } else {
              finish({ status: "failed", message: "选择图片失败，请稍后重试", rawErrMsg });
            }
          }
        });
      } catch (err) {
        finish({
          status: "failed",
          message: "选择图片失败，请稍后重试",
          rawErrMsg: extractErrMsg(err)
        });
      }
    });
  }

  function previewImages(
    source: string | null | undefined | ReadonlyArray<string | null | undefined>,
    current?: string | null
  ): Promise<PreviewImagesOutcome> {
    const rawList = Array.isArray(source) ? source : [source];
    const urls = rawList
      .map((url) => String(url || "").trim())
      .filter((url) => url.length > 0);
    if (urls.length === 0) {
      return Promise.resolve({ status: "empty" });
    }

    const wxApi = runtime.getWx();
    if (!wxApi || typeof wxApi.previewImage !== "function") {
      return Promise.resolve({ status: "failed", message: "当前环境不支持图片预览" });
    }

    // Clamp current into the sanitized urls list to avoid WeChat's black-screen preview bug.
    const requested = String(current || "").trim();
    const resolvedCurrent = requested && urls.includes(requested) ? requested : urls[0];

    return new Promise<PreviewImagesOutcome>((resolve) => {
      let settled = false;
      const finish = (outcome: PreviewImagesOutcome): void => {
        if (settled) {
          return;
        }
        settled = true;
        resolve(outcome);
      };

      try {
        wxApi.previewImage!({
          current: resolvedCurrent,
          urls,
          success: () => finish({ status: "opened", count: urls.length }),
          fail: (err) =>
            finish({
              status: "failed",
              message: "打开图片预览失败",
              rawErrMsg: extractErrMsg(err)
            })
        });
      } catch (err) {
        finish({
          status: "failed",
          message: "打开图片预览失败",
          rawErrMsg: extractErrMsg(err)
        });
      }
    });
  }

  function startVoiceRecording(options?: VoiceRecordOptions): VoiceRecordingSession {
    // Supersede any lingering recording session before rebinding global RecorderManager hooks.
    if (activeVoiceSession) {
      activeVoiceSession.cancel();
      activeVoiceSession = null;
    }

    const generation = ++recorderGeneration;
    const maxDurationMs =
      typeof options?.maxDurationMs === "number" && options.maxDurationMs > 0
        ? options.maxDurationMs
        : DEFAULT_VOICE_DURATION_MS;
    const format = options?.format || "mp3";
    const stopTimeoutMs =
      typeof options?.stopTimeoutMs === "number" && options.stopTimeoutMs > 0
        ? options.stopTimeoutMs
        : DEFAULT_VOICE_STOP_TIMEOUT_MS;

    const wxApi = runtime.getWx();
    if (!wxApi || typeof wxApi.getRecorderManager !== "function") {
      return {
        result: Promise.resolve({
          status: "failed",
          message: "当前环境不支持麦克风录音"
        }),
        stop: () => {},
        cancel: () => {}
      };
    }

    let settled = false;
    let stopping = false;
    let elapsedSeconds = 0;
    let tickTimer: TimerHandle | null = null;
    let stopWatchdog: TimerHandle | null = null;
    let resolveResult!: (outcome: VoiceRecordOutcome) => void;

    const result = new Promise<VoiceRecordOutcome>((resolve) => {
      resolveResult = resolve;
    });

    const clearTimers = (): void => {
      if (tickTimer !== null) {
        runtime.clearInterval(tickTimer);
        tickTimer = null;
      }
      if (stopWatchdog !== null) {
        runtime.clearTimeout(stopWatchdog);
        stopWatchdog = null;
      }
    };

    const settle = (outcome: VoiceRecordOutcome): void => {
      if (settled) {
        return;
      }
      settled = true;
      clearTimers();
      if (activeVoiceSession === session) {
        activeVoiceSession = null;
      }
      resolveResult(outcome);
    };

    let recorder: WechatMiniprogram.RecorderManager;
    try {
      recorder = wxApi.getRecorderManager();
    } catch (err) {
      settle({
        status: "failed",
        message: "麦克风录音暂不可用，请检查权限或改为手动输入",
        rawErrMsg: extractErrMsg(err)
      });
      const failedSession: VoiceRecordingSession = {
        result,
        stop: () => {},
        cancel: () => {}
      };
      return failedSession;
    }

    const session: VoiceRecordingSession = {
      result,
      stop() {
        if (settled || stopping) {
          return;
        }
        stopping = true;
        if (tickTimer !== null) {
          runtime.clearInterval(tickTimer);
          tickTimer = null;
        }
        // Guard against native onStop never firing after stop() on certain client versions.
        stopWatchdog = runtime.setTimeout(() => {
          settle({ status: "failed", message: "录音结束超时，请重试" });
        }, stopTimeoutMs);
        try {
          recorder.stop();
        } catch (err) {
          settle({
            status: "failed",
            message: "结束录音失败，请重试",
            rawErrMsg: extractErrMsg(err)
          });
        }
      },
      cancel() {
        if (settled) {
          return;
        }
        // Settle immediately before calling recorder.stop() so unmount/close paths never hang
        // or upload stale audio if native onStop fires asynchronously later.
        settle({ status: "cancelled" });
        try {
          recorder.stop();
        } catch {
          // Ignore already-stopped errors during cancellation or component unmount.
        }
      }
    };

    activeVoiceSession = session;

    recorder.onStop((res) => {
      if (generation !== recorderGeneration || settled) {
        return;
      }
      if (!res?.tempFilePath) {
        settle({ status: "failed", message: "未获取到有效录音文件，请重试" });
        return;
      }
      settle({
        status: "recorded",
        filePath: res.tempFilePath,
        durationMs: typeof res.duration === "number" ? res.duration : 0
      });
    });

    recorder.onError((err) => {
      if (generation !== recorderGeneration || settled) {
        return;
      }
      const rawErrMsg = extractErrMsg(err);
      if (classifyWxError(rawErrMsg) === "permission_denied") {
        settle({ status: "permission_denied" });
      } else {
        settle({
          status: "failed",
          message: "麦克风录音暂不可用，请检查权限或改为手动输入",
          rawErrMsg
        });
      }
    });

    if (typeof options?.onTick === "function") {
      const onTick = options.onTick;
      tickTimer = runtime.setInterval(() => {
        if (settled || generation !== recorderGeneration) {
          clearTimers();
          return;
        }
        elapsedSeconds += 1;
        onTick(elapsedSeconds);
      }, 1000);
    }

    try {
      recorder.start({ duration: maxDurationMs, format });
    } catch (err) {
      const rawErrMsg = extractErrMsg(err);
      if (classifyWxError(rawErrMsg) === "permission_denied") {
        settle({ status: "permission_denied" });
      } else {
        settle({
          status: "failed",
          message: "启动麦克风录音失败，请检查权限后重试",
          rawErrMsg
        });
      }
    }

    return session;
  }

  function openRemoteDocument(
    options: OpenRemoteDocumentOptions
  ): Promise<OpenRemoteDocumentOutcome> {
    const url = String(options.url || "").trim();
    if (!url) {
      return Promise.resolve({ status: "invalid_url" });
    }

    const wxApi = runtime.getWx();
    if (
      !wxApi ||
      typeof wxApi.downloadFile !== "function" ||
      typeof wxApi.openDocument !== "function"
    ) {
      return Promise.resolve({
        status: "open_failed",
        message: "当前环境不支持打开文档预览"
      });
    }

    const fileType = options.fileType || "pdf";
    const showMenu = options.showMenu !== false;

    return new Promise<OpenRemoteDocumentOutcome>((resolve) => {
      let settled = false;
      const finish = (outcome: OpenRemoteDocumentOutcome): void => {
        if (settled) {
          return;
        }
        settled = true;
        resolve(outcome);
      };

      try {
        wxApi.downloadFile!({
          url,
          success: (downloadRes) => {
            if (
              downloadRes.statusCode < 200 ||
              downloadRes.statusCode >= 300 ||
              !downloadRes.tempFilePath
            ) {
              finish({
                status: "download_failed",
                statusCode: downloadRes.statusCode,
                message: `下载 ${fileType.toUpperCase()} 失败（状态码 ${downloadRes.statusCode}）`
              });
              return;
            }
            const tempFilePath = downloadRes.tempFilePath;
            try {
              wxApi.openDocument!({
                filePath: tempFilePath,
                fileType,
                showMenu,
                success: () => finish({ status: "opened", tempFilePath }),
                fail: (openErr) => {
                  const rawErrMsg = extractErrMsg(openErr);
                  finish({
                    status: "open_failed",
                    message: rawErrMsg || "微信文档预览打开失败",
                    rawErrMsg
                  });
                }
              });
            } catch (openErr) {
              const rawErrMsg = extractErrMsg(openErr);
              finish({
                status: "open_failed",
                message: rawErrMsg || "微信文档预览打开失败",
                rawErrMsg
              });
            }
          },
          fail: (downloadErr) => {
            const rawErrMsg = extractErrMsg(downloadErr);
            finish({
              status: "download_failed",
              message: rawErrMsg || `下载 ${fileType.toUpperCase()} 文件失败`,
              rawErrMsg
            });
          }
        });
      } catch (err) {
        const rawErrMsg = extractErrMsg(err);
        finish({
          status: "download_failed",
          message: rawErrMsg || `下载 ${fileType.toUpperCase()} 文件失败`,
          rawErrMsg
        });
      }
    });
  }

  async function exportCanvasImage(
    options: ExportCanvasImageOptions
  ): Promise<ExportCanvasImageOutcome> {
    const wxApi = runtime.getWx();
    if (!wxApi || typeof wxApi.canvasToTempFilePath !== "function") {
      return { status: "failed", message: "当前环境不支持导出画布图片" };
    }

    const canvasNode = await resolveCanvasNode(options);
    if (!canvasNode) {
      return { status: "canvas_not_ready", message: "海报画布尚未就绪，请稍候重试" };
    }

    return new Promise<ExportCanvasImageOutcome>((resolve) => {
      let settled = false;
      const finish = (outcome: ExportCanvasImageOutcome): void => {
        if (settled) {
          return;
        }
        settled = true;
        resolve(outcome);
      };

      try {
        // Deliberately omit x/y/width/height so Canvas 2D exports the entire DPR-scaled
        // buffer cleanly without cropping the top-left quadrant on 2x/3x screens.
        const exportParams: WechatMiniprogram.CanvasToTempFilePathOption = {
          canvas: canvasNode as WechatMiniprogram.Canvas,
          destWidth: options.destWidth,
          destHeight: options.destHeight,
          fileType: options.fileType || "png",
          success: (fileRes) => {
            if (!fileRes.tempFilePath) {
              finish({ status: "failed", message: "导出海报图片失败，请稍后重试" });
              return;
            }
            finish({ status: "exported", filePath: fileRes.tempFilePath });
          },
          fail: (err) =>
            finish({
              status: "failed",
              message: "导出海报图片失败，请稍后重试",
              rawErrMsg: extractErrMsg(err)
            })
        };
        if (typeof options.quality === "number") {
          exportParams.quality = options.quality;
        }
        wxApi.canvasToTempFilePath!(exportParams);
      } catch (err) {
        finish({
          status: "failed",
          message: "导出海报图片失败，请稍后重试",
          rawErrMsg: extractErrMsg(err)
        });
      }
    });
  }

  function saveImageToAlbum(filePath: string): Promise<SaveImageToAlbumOutcome> {
    const cleanPath = String(filePath || "").trim();
    if (!cleanPath) {
      return Promise.resolve({ status: "failed", message: "待保存图片路径为空" });
    }

    const wxApi = runtime.getWx();
    if (!wxApi || typeof wxApi.saveImageToPhotosAlbum !== "function") {
      return Promise.resolve({ status: "failed", message: "当前环境不支持保存到相册" });
    }

    return new Promise<SaveImageToAlbumOutcome>((resolve) => {
      let settled = false;
      const finish = (outcome: SaveImageToAlbumOutcome): void => {
        if (settled) {
          return;
        }
        settled = true;
        resolve(outcome);
      };

      try {
        wxApi.saveImageToPhotosAlbum!({
          filePath: cleanPath,
          success: () => finish({ status: "saved" }),
          fail: (err) => {
            const rawErrMsg = extractErrMsg(err);
            const kind = classifyWxError(rawErrMsg);
            if (kind === "permission_denied") {
              finish({ status: "permission_denied" });
            } else if (kind === "cancelled") {
              finish({ status: "cancelled" });
            } else {
              finish({ status: "failed", message: "保存到相册失败，请稍后重试", rawErrMsg });
            }
          }
        });
      } catch (err) {
        finish({
          status: "failed",
          message: "保存到相册失败，请稍后重试",
          rawErrMsg: extractErrMsg(err)
        });
      }
    });
  }

  function openSettings(): Promise<OpenSettingsOutcome> {
    const wxApi = runtime.getWx();
    if (!wxApi || typeof wxApi.openSetting !== "function") {
      return Promise.resolve({ status: "failed", message: "当前环境不支持打开权限设置" });
    }

    return new Promise<OpenSettingsOutcome>((resolve) => {
      let settled = false;
      const finish = (outcome: OpenSettingsOutcome): void => {
        if (settled) {
          return;
        }
        settled = true;
        resolve(outcome);
      };

      try {
        wxApi.openSetting!({
          success: (res) =>
            finish({
              status: "closed",
              authSetting: (res.authSetting || {}) as Record<string, boolean>
            }),
          fail: (err) =>
            finish({
              status: "failed",
              message: "打开小程序设置页失败",
              rawErrMsg: extractErrMsg(err)
            })
        });
      } catch (err) {
        finish({
          status: "failed",
          message: "打开小程序设置页失败",
          rawErrMsg: extractErrMsg(err)
        });
      }
    });
  }

  function shareImageFile(filePath: string): Promise<ShareImageOutcome> {
    const cleanPath = String(filePath || "").trim();
    if (!cleanPath) {
      return Promise.resolve({ status: "fallback_required", reason: "failed" });
    }

    const wxApi = runtime.getWx();
    if (!wxApi || typeof wxApi.showShareImageMenu !== "function") {
      return Promise.resolve({ status: "fallback_required", reason: "unsupported" });
    }

    return new Promise<ShareImageOutcome>((resolve) => {
      let settled = false;
      const finish = (outcome: ShareImageOutcome): void => {
        if (settled) {
          return;
        }
        settled = true;
        resolve(outcome);
      };

      try {
        wxApi.showShareImageMenu!({
          path: cleanPath,
          success: () => finish({ status: "shared" }),
          fail: (err) => {
            const rawErrMsg = extractErrMsg(err);
            if (classifyWxError(rawErrMsg) === "cancelled") {
              finish({ status: "cancelled" });
            } else {
              finish({ status: "fallback_required", reason: "failed", rawErrMsg });
            }
          }
        });
      } catch (err) {
        finish({
          status: "fallback_required",
          reason: "failed",
          rawErrMsg: extractErrMsg(err)
        });
      }
    });
  }

  function scanCode(options?: ScanCodeOptions): Promise<ScanCodeOutcome> {
    const wxApi = runtime.getWx();
    if (!wxApi || typeof wxApi.scanCode !== "function") {
      return Promise.resolve({ status: "failed", message: "当前环境不支持扫码" });
    }

    return new Promise<ScanCodeOutcome>((resolve) => {
      let settled = false;
      const finish = (outcome: ScanCodeOutcome): void => {
        if (settled) {
          return;
        }
        settled = true;
        resolve(outcome);
      };

      try {
        wxApi.scanCode!({
          onlyFromCamera: Boolean(options?.onlyFromCamera),
          success: (res) => {
            const raw = String(res.result || "");
            const normalized = raw.trim().toUpperCase();
            if (!normalized) {
              finish({ status: "empty" });
              return;
            }
            finish({ status: "scanned", raw, normalized });
          },
          fail: (err) => {
            const rawErrMsg = extractErrMsg(err);
            const kind = classifyWxError(rawErrMsg);
            if (kind === "cancelled") {
              finish({ status: "cancelled" });
            } else if (kind === "permission_denied") {
              finish({ status: "permission_denied" });
            } else {
              finish({ status: "failed", message: "扫码失败，请重试", rawErrMsg });
            }
          }
        });
      } catch (err) {
        finish({
          status: "failed",
          message: "扫码失败，请重试",
          rawErrMsg: extractErrMsg(err)
        });
      }
    });
  }

  function makePhoneCall(phoneNumber: string | null | undefined): Promise<PhoneCallOutcome> {
    const cleanPhone = String(phoneNumber || "").trim();
    if (!cleanPhone) {
      return Promise.resolve({ status: "invalid_number" });
    }

    const wxApi = runtime.getWx();
    if (!wxApi || typeof wxApi.makePhoneCall !== "function") {
      return Promise.resolve({ status: "failed", message: "当前环境不支持拨打电话" });
    }

    return new Promise<PhoneCallOutcome>((resolve) => {
      let settled = false;
      const finish = (outcome: PhoneCallOutcome): void => {
        if (settled) {
          return;
        }
        settled = true;
        resolve(outcome);
      };

      try {
        wxApi.makePhoneCall!({
          phoneNumber: cleanPhone,
          success: () => finish({ status: "called" }),
          fail: (err) => {
            const rawErrMsg = extractErrMsg(err);
            if (classifyWxError(rawErrMsg) === "cancelled") {
              finish({ status: "cancelled" });
            } else {
              finish({ status: "failed", message: "拨打电话失败", rawErrMsg });
            }
          }
        });
      } catch (err) {
        finish({
          status: "failed",
          message: "拨打电话失败",
          rawErrMsg: extractErrMsg(err)
        });
      }
    });
  }

  function chooseAction<T extends { label: string }>(
    items: ReadonlyArray<T>,
    options?: ActionSheetOptions
  ): Promise<ChooseActionOutcome<T>> {
    if (!items || items.length === 0 || items.length > MAX_ACTION_SHEET_ITEMS) {
      return Promise.resolve({
        status: "failed",
        message: `操作菜单项数量需在 1 至 ${MAX_ACTION_SHEET_ITEMS} 项之间`
      });
    }

    const wxApi = runtime.getWx();
    if (!wxApi || typeof wxApi.showActionSheet !== "function") {
      return Promise.resolve({ status: "failed", message: "当前环境不支持操作菜单" });
    }

    return new Promise<ChooseActionOutcome<T>>((resolve) => {
      let settled = false;
      const finish = (outcome: ChooseActionOutcome<T>): void => {
        if (settled) {
          return;
        }
        settled = true;
        resolve(outcome);
      };

      try {
        const sheetParams: WechatMiniprogram.ShowActionSheetOption = {
          itemList: items.map((item) => item.label),
          success: (res) => {
            const chosen = items[res.tapIndex];
            if (!chosen) {
              finish({ status: "cancelled" });
              return;
            }
            finish({ status: "selected", item: chosen, index: res.tapIndex });
          },
          fail: (err) => {
            const rawErrMsg = extractErrMsg(err);
            if (classifyWxError(rawErrMsg) === "cancelled") {
              finish({ status: "cancelled" });
            } else {
              finish({ status: "failed", message: "打开操作菜单失败", rawErrMsg });
            }
          }
        };
        if (options?.alertText) {
          sheetParams.alertText = options.alertText;
        }
        if (options?.itemColor) {
          sheetParams.itemColor = options.itemColor;
        }
        wxApi.showActionSheet!(sheetParams);
      } catch (err) {
        finish({
          status: "failed",
          message: "打开操作菜单失败",
          rawErrMsg: extractErrMsg(err)
        });
      }
    });
  }

  function copyText(text: string | null | undefined): Promise<CopyTextOutcome> {
    const cleanText = String(text || "");
    if (!cleanText) {
      return Promise.resolve({ status: "empty" });
    }

    const wxApi = runtime.getWx();
    if (!wxApi || typeof wxApi.setClipboardData !== "function") {
      return Promise.resolve({ status: "failed", message: "当前环境不支持复制文本" });
    }

    return new Promise<CopyTextOutcome>((resolve) => {
      let settled = false;
      const finish = (outcome: CopyTextOutcome): void => {
        if (settled) {
          return;
        }
        settled = true;
        resolve(outcome);
      };

      try {
        wxApi.setClipboardData!({
          data: cleanText,
          success: () => finish({ status: "copied" }),
          fail: (err) =>
            finish({
              status: "failed",
              message: "复制文本失败",
              rawErrMsg: extractErrMsg(err)
            })
        });
      } catch (err) {
        finish({
          status: "failed",
          message: "复制文本失败",
          rawErrMsg: extractErrMsg(err)
        });
      }
    });
  }

  function scrollTo(target: string | ScrollToOptions): Promise<ScrollOutcome> {
    const opts: ScrollToOptions = typeof target === "string" ? { selector: target } : target;
    const wxApi = runtime.getWx();
    if (!wxApi || typeof wxApi.pageScrollTo !== "function") {
      return Promise.resolve({ status: "failed", message: "当前环境不支持页面滚动" });
    }

    return new Promise<ScrollOutcome>((resolve) => {
      let settled = false;
      const finish = (outcome: ScrollOutcome): void => {
        if (settled) {
          return;
        }
        settled = true;
        resolve(outcome);
      };

      try {
        const scrollParams: WechatMiniprogram.PageScrollToOption = {
          duration:
            typeof opts.durationMs === "number" ? opts.durationMs : DEFAULT_SCROLL_DURATION_MS,
          success: () => finish({ status: "scrolled" }),
          fail: (err) =>
            finish({
              status: "failed",
              message: "页面滚动失败",
              rawErrMsg: extractErrMsg(err)
            })
        };
        if (opts.selector) {
          scrollParams.selector = opts.selector;
        }
        if (typeof opts.scrollTop === "number") {
          scrollParams.scrollTop = opts.scrollTop;
        }
        wxApi.pageScrollTo!(scrollParams);
      } catch (err) {
        finish({
          status: "failed",
          message: "页面滚动失败",
          rawErrMsg: extractErrMsg(err)
        });
      }
    });
  }

  return {
    pickImage,
    previewImages,
    startVoiceRecording,
    openRemoteDocument,
    exportCanvasImage,
    saveImageToAlbum,
    openSettings,
    shareImageFile,
    scanCode,
    makePhoneCall,
    chooseAction,
    copyText,
    scrollTo
  };
}

export const wechatDevice: WechatDevicePort = createWechatDeviceAdapter();
