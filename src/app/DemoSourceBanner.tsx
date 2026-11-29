import { useState } from "react";
import { Button } from "../shared/ui/ios/controls";
import { IClose } from "../shared/ui/icons";
import { invoke, hasHarmonyBridge } from "../hg-bridge/core";
import { tr } from "../shared/i18n";
import { useStore } from "../shared/model/store";
import { DEMO_OFFLINE_ID, isDemoOnlyState, useSourcePilotState } from "../shared/lib/sourcePilot";

/* v3 壳（A 方案）：不阻断启动。仅当「只装了离线示例源、没有正式源」时提示，
   可关闭并记住；移除示例源后自动消失。 */
const DISMISS_KEY = "hghubx_demo_banner_dismissed";

function readDismissed(): boolean {
  try {
    return localStorage.getItem(DISMISS_KEY) === "1";
  } catch {
    return false;
  }
}

export default function DemoSourceBanner() {
  const { toast, fs, clean, locked } = useStore();
  const { state, refresh } = useSourcePilotState();
  const [dismissed, setDismissed] = useState(readDismissed);
  const [busy, setBusy] = useState(false);

  if (!hasHarmonyBridge() || fs || clean || locked || dismissed) return null;
  if (!isDemoOnlyState(state)) return null;

  const dismiss = (): void => {
    setDismissed(true);
    try {
      localStorage.setItem(DISMISS_KEY, "1");
    } catch {
      /* ignore */
    }
  };

  const removeDemo = (): void => {
    if (busy) return;
    setBusy(true);
    void invoke("source_remove", { id: DEMO_OFFLINE_ID })
      .then(() => {
        window.dispatchEvent(new CustomEvent("hg:sources-changed"));
        refresh();
        toast(tr("已移除示例源"), "ok");
      })
      .catch((e) => toast(e instanceof Error ? e.message : String(e), "info"))
      .finally(() => setBusy(false));
  };

  return (
    <div
      role="status"
      className="shrink-0 flex items-center justify-between gap-2 border-b border-s3 bg-s2/95 px-3 py-1.5 text-[12px]"
      style={{ paddingTop: "calc(var(--sat, 0px) + 4px)" }}
    >
      <span className="truncate text-dim">{tr("当前只有离线示例源")}</span>
      <div className="flex shrink-0 items-center gap-1">
        <Button
          disabled={busy}
          onClick={() => void removeDemo()}
          className="h-7 rounded-(--r-sm) bg-s3 px-2.5 text-[11px] font-medium text-on pressable disabled:opacity-50"
        >
          {busy ? tr("移除中…") : tr("移除示例源")}
        </Button>
        <Button onClick={dismiss} aria-label={tr("不再提示")} className="ios-icon-button h-7 w-7">
          <IClose size={12} />
        </Button>
      </div>
    </div>
  );
}
