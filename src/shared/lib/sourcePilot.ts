import { useCallback, useEffect, useState } from "react";
import { invoke, hasHarmonyBridge } from "../../hg-bridge/core";

export const DEMO_OFFLINE_ID = "com.hghubx.demo-offline";

export interface SourceInstallEntry {
  id: string;
  name: string;
  version: string;
  trusted: boolean;
  updatedAt: number;
  signatureStatus?: string;
  signatureKeyId?: string;
  signatureFingerprint?: string;
  versions?: string[];
}

export interface SourcePilotState {
  runtime: string;
  pilot: boolean;
  activeId: string | null;
  previousId: string | null;
  allowUntrusted: boolean;
  installed: SourceInstallEntry[];
}

/** 只有鸿蒙宿主注册了 source_* 命令；其他平台返回 null，由调用方自行降级。 */
export function useSourcePilotState(): { state: SourcePilotState | null; refresh: () => void } {
  const [state, setState] = useState<SourcePilotState | null>(null);
  const refresh = useCallback((): void => {
    if (!hasHarmonyBridge()) return;
    void invoke<SourcePilotState>("source_state")
      .then((next) => setState(next))
      .catch(() => undefined);
  }, []);
  useEffect(() => {
    refresh();
    const handler = (): void => refresh();
    window.addEventListener("hg:sources-changed", handler);
    return () => window.removeEventListener("hg:sources-changed", handler);
  }, [refresh]);
  return { state, refresh };
}

/** “只装了离线示例源、没有任何正式源”。v3 壳 A 方案只在这个状态下提示。 */
export function isDemoOnlyState(state: SourcePilotState | null): boolean {
  if (!state || state.installed.length === 0) return false;
  return state.installed.every((entry) => entry.id === DEMO_OFFLINE_ID);
}
