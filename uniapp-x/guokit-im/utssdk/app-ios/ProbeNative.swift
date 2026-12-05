import Foundation
import DCloudUTSFoundation
import GuokitIM

public class ProbeNative {
	public static func info() -> String {
		return "ios sdk=" + GuokitIMInfo.version
	}
}
