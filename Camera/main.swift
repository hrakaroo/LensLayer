// Adapted from Emyn by Benedikt Terhechte (MIT).
// https://github.com/terhechte/Emyn — see THIRD_PARTY_LICENSE.txt for the original notice.
import CoreMediaIO
import Foundation

let providerSource = LensLayerVirtualCameraProviderSource(clientQueue: nil)
CMIOExtensionProvider.startService(provider: providerSource.provider)

CFRunLoopRun()
