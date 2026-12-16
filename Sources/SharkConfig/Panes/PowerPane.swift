import SharkKit
import SwiftUI

struct PowerPane: View {
    @EnvironmentObject private var model: MouseModel
    let lighting: Lighting?
    let sensor: SensorOptions?

    var body: some View {
        Group {
            if let lighting {
                let power = PowerSettings(lighting)
                Section {
                    AssumedWarning(keys: [.lighting])
                    CommitSlider(
                        title: "Sleep After",
                        value: power.sleepSteps,
                        range: power.sleepStepRange,
                        text: { duration(seconds: $0 * power.sleepStepSeconds) }
                    ) { value in
                        var new = power
                        new.sleepSteps = value
                        model.setPower(new)
                    }
                    CommitSlider(
                        title: "Deep Sleep After",
                        value: power.deepSleepMinutes,
                        range: PowerSettings.deepSleepRange,
                        text: { duration(seconds: $0 * 60) }
                    ) { value in
                        var new = power
                        new.deepSleepMinutes = value
                        model.setPower(new)
                    }
                } header: {
                    Text("Power")
                } footer: {
                    Text("How long the mouse waits without movement before saving power. These apply when it runs on battery.")
                }
                Section {
                    CommitSlider(
                        title: "Key Response Time",
                        value: power.debounceSteps,
                        range: PowerSettings.debounceStepRange,
                        text: { "\($0 * 2) ms" }
                    ) { value in
                        var new = power
                        new.debounceSteps = value
                        model.setPower(new)
                    }
                } header: {
                    Text("Buttons")
                } footer: {
                    Text("How long a button must stay pressed before the click counts. Higher values prevent accidental double clicks; lower values respond faster.")
                }
            }
            if let sensor {
                Section("Sensor") {
                    AssumedWarning(keys: [.dpi])
                    Toggle(isOn: sensorBinding(sensor, \.rippleControl)) {
                        HelpLabel(title: "Ripple Control", help: "Smooths out small jitter in the sensor's readings, which is most visible at high DPI. It adds a slight delay, so many players turn it off for fast games.")
                    }
                    Toggle(isOn: sensorBinding(sensor, \.angleSnap)) {
                        HelpLabel(title: "Angle Snapping", help: "Straightens movements that are almost horizontal or vertical, which helps when drawing straight lines. It makes the pointer follow your hand less exactly, so it is usually left off.")
                    }
                    if let motionSync = sensor.motionSync {
                        Toggle(isOn: Binding(get: { motionSync }, set: { isOn in
                            var new = sensor
                            new.motionSync = isOn
                            model.setSensor(new)
                        })) {
                            HelpLabel(title: "Motion Sync", help: "Times the sensor's readings to match the moments the mouse reports to the computer, for more even tracking. It adds a very small delay and uses a little more battery.")
                        }
                    }
                    if let distances = model.knownModel?.liftOffDistances,
                       !distances.isEmpty,
                       let current = sensor.liftOffDistance {
                        Picker(selection: Binding(get: { current }, set: { distance in
                            var new = sensor
                            new.liftOffDistance = distance
                            model.setSensor(new)
                        })) {
                            ForEach(distances, id: \.self) { Text($0.label).tag($0) }
                        } label: {
                            HelpLabel(title: "Lift-Off Distance", help: "How far the mouse can be lifted off the surface before it stops tracking. A lower distance keeps the pointer still when you lift and reposition the mouse.")
                        }
                    }
                }
            }
            if lighting == nil && sensor == nil { MissingReport() }
        }
        .disabled(!model.canWrite)
    }
}

extension PowerPane {
    fileprivate func sensorBinding(
        _ sensor: SensorOptions,
        _ option: WritableKeyPath<SensorOptions, Bool>
    ) -> Binding<Bool> {
        Binding(get: { sensor[keyPath: option] }, set: { isOn in
            var new = sensor
            new[keyPath: option] = isOn
            model.setSensor(new)
        })
    }
}
