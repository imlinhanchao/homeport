import {
  FlutterAbility,
  FlutterEngine,
  MethodCall,
  MethodChannel,
  MethodResult,
} from '@ohos/flutter_ohos';
import { window } from '@kit.ArkUI';
import { GeneratedPluginRegistrant } from '../plugins/GeneratedPluginRegistrant';

export default class EntryAbility extends FlutterAbility {
  configureFlutterEngine(flutterEngine: FlutterEngine) {
    super.configureFlutterEngine(flutterEngine);
    GeneratedPluginRegistrant.registerWith(flutterEngine);

    const wakelockChannel = new MethodChannel(
      flutterEngine.dartExecutor.getBinaryMessenger(),
      'org.hancel.homeport/wakelock'
    );
    wakelockChannel.setMethodCallHandler({
      onMethodCall: (call: MethodCall, result: MethodResult): void => {
        if (call.method === 'setKeepScreenOn') {
          const enabled = Boolean(call.argument('enabled'));
          window.getLastWindow(this.context)
            .then((win) => win.setWindowKeepScreenOn(enabled))
            .catch(() => {});
          result.success(null);
        } else {
          result.notImplemented();
        }
      },
    });
  }
}
