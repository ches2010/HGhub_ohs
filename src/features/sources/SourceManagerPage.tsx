import { Button } from "../../shared/ui/ios/controls";
import { IBack } from "../../shared/ui/icons";
import { tr } from "../../shared/i18n";
import SourceManagerSettings from "../settings/SourceManagerSettings";

/* v3 壳（A 方案）：把源管理从「设置分区」提升为独立整页；入口在 设置 → 视频源。
   复用 P7/P8 已有的导入、测试、更新、分享、移除、历史版本回滚能力，不重复实现。 */
export default function SourceManagerPage({ onBack }: { onBack: () => void; wide: boolean }) {
  return (
    <div className="ios-page ios-settings-page absolute inset-0 bg-bg flex flex-col">
      <div data-settings-header className="ios-settings-header shrink-0">
        <div className="ios-settings-column">
          <Button onClick={onBack} aria-label={tr("返回")} className="ios-icon-button">
            <IBack size={20} />
          </Button>
        </div>
      </div>
      <div data-settings-scroll className="ios-page-body flex-1 min-h-0 scroll-y">
        <div className="ios-settings-column ios-settings-content">
          <div className="pt-1 pb-4">
            <h1 className="ios-page-title text-on">{tr("视频源")}</h1>
            <p className="mt-1 text-[12px] text-mut">{tr("导入、测试、更新与版本回滚（实验功能）")}</p>
          </div>
          <SourceManagerSettings />
        </div>
      </div>
    </div>
  );
}
