import UIAbility from '@ohos.app.ability.UIAbility';
import hilog from '@ohos.hilog';
import window from '@ohos.window';
import AbilityConstant from '@ohos.app.ability.AbilityConstant';
import Want from '@ohos.app.ability.Want';

export default class EntryAbility extends UIAbility {
  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(0x3200, 'MuPdfReader', '%{public}s', 'Ability onCreate');
  }

  onDestroy(): void {
    hilog.info(0x3200, 'MuPdfReader', '%{public}s', 'Ability onDestroy');
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    hilog.info(0x3200, 'MuPdfReader', '%{public}s', 'Ability onWindowStageCreate');
    windowStage.loadContent('pages/Index', (err) => {
      if (err.code) {
        hilog.error(0x3200, 'MuPdfReader', 'Failed to load content. Code: %{public}d', err.code);
        return;
      }
      hilog.info(0x3200, 'MuPdfReader', '%{public}s', 'Succeeded in loading content');
    });
  }

  onWindowStageDestroy(): void {
    hilog.info(0x3200, 'MuPdfReader', '%{public}s', 'Ability onWindowStageDestroy');
  }

  onForeground(): void {
    hilog.info(0x3200, 'MuPdfReader', '%{public}s', 'Ability onForeground');
  }

  onBackground(): void {
    hilog.info(0x3200, 'MuPdfReader', '%{public}s', 'Ability onBackground');
  }
}
