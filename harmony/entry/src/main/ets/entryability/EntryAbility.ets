import { AbilityConstant, UIAbility, Want } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { window } from '@kit.ArkUI';
import { BusinessError } from '@kit.BasicServicesKit';
import { getSharedBridge, setPendingDeepLink } from '../core/Bridge';
import quickjsSpike from 'libquickjs_spike.so';
import { SourceManager, DEMO_ID } from '../core/SourceManager';

const TAG: string = 'HGhubX';

export default class EntryAbility extends UIAbility {
  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(0x0000, TAG, 'onCreate');
    hilog.info(0x0000, TAG, 'quickjs test begin');
    try {
      const result: string = quickjsSpike.evaluate('1 + 1');
      hilog.info(0x0000, TAG, 'quickjs eval: %{public}s', result);
    } catch (err) {
      const message: string = err instanceof Error ? err.message : String(err);
      hilog.error(0x0000, TAG, 'quickjs eval failed: %{public}s', message);
    }
    this.runSourcePilotTest();
    this.captureDeepLink(want);
  }

  onNewWant(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(0x0000, TAG, 'onNewWant');
    this.captureDeepLink(want);
  }

  /** 系统层 hghubx://import?src=... 深链：暂存给前端取走（P6） */
  private captureDeepLink(want: Want): void {
    const uri = want.uri;
    if (typeof uri === 'string' && uri.toLowerCase().startsWith('hghubx://')) {
      setPendingDeepLink(uri);
    }
  }

  private runSourcePilotTest(): void {
    const manager = new SourceManager(this.context);
    const before = manager.state();
    const firstRun: boolean = before.installed.length === 0;
    const hadActiveAtBoot: boolean = before.activeId !== null;
    /* v3 壳：自检只在「空库首启」时播下示例源；并且只在没有激活源时才激活它。
       否则每次冷启动都会顶掉用户自己选的正式源，还会把已移除的示例源又装回来。 */
    if (firstRun) {
      manager.importDemo()
        .then(() => this.afterDemoSeed(manager, firstRun, hadActiveAtBoot))
        .catch((err: Error) => {
          hilog.error(0x0000, TAG, 'source pilot failed: %{public}s', err.message);
        });
      return;
    }
    this.afterDemoSeed(manager, firstRun, hadActiveAtBoot);
  }

  private afterDemoSeed(manager: SourceManager, firstRun: boolean, hadActiveAtBoot: boolean): void {
    hilog.info(0x0000, TAG, 'source pilot state: %{public}s', JSON.stringify(manager.state()));
    const current = manager.state();
    let demoInstalled: boolean = false;
    for (const item of current.installed) {
      if (item.id === DEMO_ID) {
        demoInstalled = true;
        break;
      }
    }
    if (demoInstalled && (firstRun || !hadActiveAtBoot)) {
      manager.activate(DEMO_ID);
      hilog.info(0x0000, TAG, 'source pilot active: %{public}s', JSON.stringify(manager.state()));
    }
    if (!demoInstalled) {
      this.logHostAndPackage(manager);
      return;
    }
    manager.test(DEMO_ID)
      .then((result: string) => {
        const head: string = result.length > 160 ? result.substring(0, 160) : result;
        hilog.info(0x0000, TAG, 'source pilot test: %{public}s', head);
      })
      .catch((err: Error) => {
        hilog.error(0x0000, TAG, 'source pilot test failed: %{public}s', err.message);
      })
      .then(() => this.logHostAndPackage(manager));
  }

  private logHostAndPackage(manager: SourceManager): void {
    manager.hostPilotCheck()
      .then((hostResult: string) => {
        const head: string = hostResult.length > 240 ? hostResult.substring(0, 240) : hostResult;
        hilog.info(0x0000, TAG, 'source host pilot: %{public}s', head);
        return manager.packagePilotCheck()
          .then((packageResult: string) => {
            const packageHead: string = packageResult.length > 240 ? packageResult.substring(0, 240) : packageResult;
            hilog.info(0x0000, TAG, 'source package pilot: %{public}s', packageHead);
          })
          .catch((err: Error) => {
            hilog.error(0x0000, TAG, 'source package pilot failed: %{public}s', err.message);
          });
      })
      .catch((err: Error) => {
        hilog.error(0x0000, TAG, 'source host pilot failed: %{public}s', err.message);
      });
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    windowStage.loadContent('pages/Index', (err) => {
      if (err.code) {
        hilog.error(0x0000, TAG, 'loadContent failed: %{public}s', JSON.stringify(err));
        return;
      }
      this.setupImmersiveWindow(windowStage);
    });
  }

  /**
   * 全面屏适配：让 ArkWeb 延伸到状态栏/导航条区域，并保持系统栏透明。
   * 前端已有 viewport-fit=cover + safe-area 避让，页面控件不会切入系统栏。
   */
  private setupImmersiveWindow(windowStage: window.WindowStage): void {
    windowStage.getMainWindow().then((mainWindow: window.Window) => {
      mainWindow.setWindowBackgroundColor('#071218');
      mainWindow.setWindowLayoutFullScreen(true).then(() => {
        const systemBarProperties: window.SystemBarProperties = {
          statusBarColor: '#00000000',
          statusBarContentColor: '#FFFFFF',
          navigationBarColor: '#00000000',
          navigationBarContentColor: '#FFFFFF'
        };
        return mainWindow.setWindowSystemBarProperties(systemBarProperties);
      }).then(() => {
        hilog.info(0x0000, TAG, 'immersive window enabled');
      }).catch((err: BusinessError) => {
        hilog.warn(0x0000, TAG, 'immersive window setup failed: %{public}d %{public}s',
          err.code, err.message);
      });
    }).catch((err: BusinessError) => {
      hilog.warn(0x0000, TAG, 'getMainWindow failed: %{public}d %{public}s', err.code, err.message);
    });
  }

  /** Ability 级兜底：页面级 onBackPress 未命中时也不销毁 Ability。 */
  onBackPressed(): boolean {
    const bridge = getSharedBridge();
    return bridge !== null ? bridge.handleBack() : true;
  }

  onWindowStageDestroy(): void {
    hilog.info(0x0000, TAG, 'onWindowStageDestroy');
  }

  onForeground(): void {}

  onBackground(): void {}

  onDestroy(): void {}
}
