@preconcurrency import House
import SwiftUI

private let previewSizes = [(150_000, "150k faces"), (300_000, "300k faces"), (600_000, "600k faces")]

/// How a model is made: COLMAP's and OpenMVS's settings.
struct ReconstructSettingsForm: View {
    @Binding var settings: RunSettings

    var body: some View {
        ChoiceLine("Features", $settings.features, [("SIFT", "SIFT, about 30 min for 300 frames"), ("ALIKED", "ALIKED, learned, for blank walls")])
        ChoiceLine("Matcher", $settings.matcher, [("BRUTEFORCE", "Brute force"), ("LIGHTGLUE", "LightGlue, learned, takes hours")])
        ChoiceLine("Pairs", $settings.matching, [("vocab", "By likeness"), ("sequential", "In order"), ("exhaustive", "Every pair")])
        ChoiceLine("Density", $settings.resLevel, [(1, "Half resolution, slow"), (2, "A quarter"), (3, "An eighth, fast")])
        ChoiceLine("To measure", $settings.measures, [3, 4, 6, 8].map { ($0, "\($0) lengths") })
        ChoiceLine("Preview", $settings.previewFaces, previewSizes)
    }
}

/// How a plan is drawn.
struct LayoutSettingsForm: View {
    @Binding var settings: RunSettings

    var body: some View {
        ChoiceLine("Picture", $settings.pxPerM, [(25, "25 pixels a metre"), (50, "50 pixels a metre"), (100, "100 pixels a metre")])
        ChoiceLine("Contours", $settings.contourM, [(0.1, "Every 0.10 m"), (0.25, "Every 0.25 m"), (0.5, "Every 0.50 m")])
        ChoiceLine("Sheet", $settings.sheetScale, [(50, "1:50"), (100, "1:100"), (200, "1:200")])
        ChoiceLine("Walls", $settings.wallJumpM, [(0.3, "0.3 m tall and more"), (0.5, "0.5 m tall and more"), (0.8, "0.8 m tall and more")])
        ChoiceLine("Boundary", $settings.boundary, [("walls", "From the walls"), ("footprint", "From the ground, where walls are missing")])
        ChoiceLine("Jogs", $settings.minEdgeM, [(0.8, "Straightened under 0.8 m"), (1.2, "Straightened under 1.2 m"), (2.0, "Straightened under 2.0 m")])
        ChoiceLine("Preview", $settings.previewFaces, previewSizes)
    }
}

/// Who names what is there, on how many frames.
struct IdentifySettingsForm: View {
    @Binding var settings: RunSettings

    var body: some View {
        ChoiceLine("Named by", $settings.vlm, [("qwen-local", "Qwen2.5-VL here, about 30 s a frame"), ("claude", "Claude, hosted, needs a key"), ("none", "Nobody, regions only")])
        ChoiceLine("Frames", $settings.every, [(6, "Every 6th"), (10, "Every 10th"), (15, "Every 15th")])
        ChoiceLine("At most", $settings.framesCap, [(30, "30 frames"), (60, "60 frames"), (100, "100 frames")])
        ChoiceLine("Regions", $settings.sam, [("facebook/sam-vit-base", "SAM base, fast"), ("facebook/sam-vit-large", "SAM large"), ("facebook/sam-vit-huge", "SAM huge, best and slow")])
        HouseFormLine("Review") { HouseSwitch(isOn: Binding(get: { settings.review == 1 }, set: { settings.review = $0 ? 1 : 0 }), label: "Look at each thing again afterwards") }
    }
}

struct EditSettingsForm: View {
    @Binding var settings: RunSettings
    var body: some View { ChoiceLine("Preview", $settings.previewFaces, previewSizes) }
}

struct FrameSettingsForm: View {
    @Binding var fps: Double
    @Binding var maxFrames: Int
    @Binding var hdr: String

    var body: some View {
        ChoiceLine("Frames", $fps, [(1, "1 a second"), (2, "2 a second"), (3, "3 a second"), (4, "4 a second")])
        ChoiceLine("At most", $maxFrames, [(200, "200 frames"), (400, "400, for a walk of 3 to 5 minutes"), (600, "600, for 7 minutes"), (900, "900 frames")])
        ChoiceLine("HDR", $hdr, [("auto", "As the video says"), ("none", "None"), ("hlg", "HLG"), ("pq", "PQ")])
    }
}
