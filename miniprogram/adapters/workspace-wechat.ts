// Production WeChat Mini Program adapter wiring WorkspaceFlow into pages/workspace/index.

import { ENV_CONFIG } from "../config/env";
import {
  createWorkspaceFlow,
  WorkspaceFlow,
  WorkspaceViewState
} from "../modules/workspace-flow";
import { ApiClient } from "../services/api";
import { SessionService } from "../services/session";

export interface WechatWorkspaceHost {
  setData(patch: Partial<WorkspaceViewState>): void;
}

// Mounts WorkspaceFlow onto the WeChat workspace Page host and pushes initial view state.
export function mountWechatWorkspaceFlow(host: WechatWorkspaceHost): WorkspaceFlow {
  const flow = createWorkspaceFlow(
    {
      session: SessionService,
      backend: {
        fetchParentStudents: () => ApiClient.fetchParentStudents()
      }
    },
    {
      render(patch) {
        if (Object.keys(patch).length > 0) {
          host.setData(patch);
        }
      },
      navigateTo(url: string) {
        wx.navigateTo({ url });
      }
    },
    {
      enableDevMockLogin: ENV_CONFIG.enableDevMockLogin
    }
  );
  host.setData(flow.getState());
  return flow;
}
