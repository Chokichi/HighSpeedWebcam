import CoreMedia
import SwiftUI

struct VideoProgressBarView: View {
    let currentTime: CMTime
    let duration: CMTime
    let clipInPoint: CMTime?
    let clipOutPoint: CMTime?
    let onSeek: (CMTime) -> Void

    @State private var dragProgress: CGFloat?

    private var durationSeconds: Double {
        CMTimeGetSeconds(duration)
    }

    private var currentProgress: CGFloat {
        if let drag = dragProgress { return drag }
        guard durationSeconds > 0 else { return 0 }
        return CGFloat(CMTimeGetSeconds(currentTime) / durationSeconds)
    }

    private func progressFor(inPoint: CMTime?) -> CGFloat? {
        guard let pt = inPoint, durationSeconds > 0 else { return nil }
        return CGFloat(CMTimeGetSeconds(pt) / durationSeconds)
    }

    private func progressFor(outPoint: CMTime?) -> CGFloat? {
        guard let pt = outPoint, durationSeconds > 0 else { return nil }
        return CGFloat(CMTimeGetSeconds(pt) / durationSeconds)
    }

    private func timeFor(progress: CGFloat) -> CMTime {
        let sec = Double(progress) * durationSeconds
        return CMTime(seconds: sec, preferredTimescale: 600)
    }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                // Track background
                RoundedRectangle(cornerRadius: 2)
                    .fill(Color.gray.opacity(0.4))
                    .frame(height: 6)

                // In-point marker
                if let inProgress = progressFor(inPoint: clipInPoint), inProgress > 0 {
                    RoundedRectangle(cornerRadius: 1)
                        .fill(Color.green)
                        .frame(width: 3, height: 10)
                        .offset(x: inProgress * geo.size.width - 1.5)
                        .allowsHitTesting(false)
                }

                // Out-point marker
                if let outProgress = progressFor(outPoint: clipOutPoint), outProgress < 1 {
                    RoundedRectangle(cornerRadius: 1)
                        .fill(Color.red)
                        .frame(width: 3, height: 10)
                        .offset(x: outProgress * geo.size.width - 1.5)
                        .allowsHitTesting(false)
                }

                // Highlighted clip range
                if let inP = progressFor(inPoint: clipInPoint),
                   let outP = progressFor(outPoint: clipOutPoint),
                   inP < outP {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color.accentColor.opacity(0.3))
                        .frame(width: max(0, (outP - inP) * geo.size.width), height: 6)
                        .offset(x: inP * geo.size.width)
                        .allowsHitTesting(false)
                }

                // Progress fill
                RoundedRectangle(cornerRadius: 2)
                    .fill(Color.accentColor)
                    .frame(width: max(0, currentProgress * geo.size.width), height: 6)

                // Playhead thumb
                Circle()
                    .fill(Color.white)
                    .frame(width: 12, height: 12)
                    .shadow(color: .black.opacity(0.3), radius: 1)
                    .offset(x: currentProgress * geo.size.width - 6)
                    .allowsHitTesting(false)
            }
            .frame(height: 12)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let prog = min(1, max(0, value.location.x / geo.size.width))
                        dragProgress = prog
                        onSeek(timeFor(progress: prog))
                    }
                    .onEnded { value in
                        let prog = min(1, max(0, value.location.x / geo.size.width))
                        dragProgress = nil
                        onSeek(timeFor(progress: prog))
                    }
            )
            .onTapGesture { location in
                let prog = min(1, max(0, location.x / geo.size.width))
                onSeek(timeFor(progress: prog))
            }
        }
        .frame(height: 12)
    }
}
