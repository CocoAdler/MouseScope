//
//  ZoomGesture.swift
//  MouseScopeAgent
//
//  Turns Control + vertical mouse-wheel ticks into a trackpad pinch: a stream of
//  magnify gesture events with began, changed and ended phases, posted from the
//  agent's session tap so they reach the window under the pointer exactly like a
//  real pinch.
//

import CoreGraphics
import Foundation
import os

private let zoomLogger = Logger(subsystem: "com.adlerscope.mousescope.agent", category: "ZoomGesture")

/// The gesture encoding is not public API: CoreGraphics declares no event type
/// or fields for gestures. The values below are those a real trackpad pinch
/// carries (see DECISIONS.md, "Control-scroll zoom"). AppKit turns such an
/// event into `NSEvent.EventType.magnify`.
private enum MagnifyEncoding {
    static let eventType = CGEventType(rawValue: 29)
    static let subtypeField = CGEventField(rawValue: 110)
    static let magnificationField = CGEventField(rawValue: 113)
    static let phaseField = CGEventField(rawValue: 132)
    static let subtypeMagnify: Int64 = 8

    /// `CGGesturePhase` values, which is what the phase field holds.
    enum Phase: Int64 {
        case began = 1
        case changed = 2
        case ended = 4
    }
}

/// State of one Control-scroll zoom gesture. Lives on the agent's run loop: the
/// tap callback and the timer below fire on the same thread, so no locking.
final class ZoomGesture {
    /// Change in magnification per wheel detent (0.08 ≈ 8 % per click).
    private static let magnificationPerTick = 0.08
    /// A detent is spread over several events at roughly the rate a trackpad
    /// reports a pinch, so the zoom looks continuous rather than stepped.
    private static let stepInterval: CFTimeInterval = 0.016
    private static let fractionPerStep = 0.35
    private static let minimumStep = 0.0005
    /// With no detent for this long the gesture ends, as when fingers lift.
    private static let idleTimeout: CFTimeInterval = 0.25

    private var isActive = false
    private var anchor = CGPoint.zero
    private var pending = 0.0
    private var lastTickTime: CFAbsoluteTime = 0
    private var proxy: CGEventTapProxy?
    private var timer: CFRunLoopTimer?

    /// Feeds one wheel event into the gesture. The first tick begins a gesture
    /// anchored at its location; later ticks keep that anchor, because AppKit
    /// binds a gesture to the view under the pointer when it began.
    func handleWheelTick(lineDelta: Int64, at location: CGPoint, proxy: CGEventTapProxy) {
        self.proxy = proxy
        if !isActive {
            isActive = true
            anchor = location
            pending = 0
            post(.began, magnification: 0)
            startTimer()
            zoomLogger.debug("Zoom gesture began at (\(location.x), \(location.y))")
        }
        pending += Double(lineDelta) * Self.magnificationPerTick
        lastTickTime = CFAbsoluteTimeGetCurrent()
    }

    /// Ends a running gesture at once, delivering any magnification still
    /// pending. Called when Control is released, the tap was disabled, or the
    /// feature was switched off.
    func finish() {
        guard isActive else { return }
        if pending != 0 {
            post(.changed, magnification: pending)
            pending = 0
        }
        post(.ended, magnification: 0)
        stopTimer()
        isActive = false
        zoomLogger.debug("Zoom gesture ended")
    }

    private func step() {
        if abs(pending) > Self.minimumStep {
            var chunk = pending * Self.fractionPerStep
            if abs(pending - chunk) < Self.minimumStep { chunk = pending }
            pending -= chunk
            post(.changed, magnification: chunk)
        } else if CFAbsoluteTimeGetCurrent() - lastTickTime >= Self.idleTimeout {
            finish()
        }
    }

    private func startTimer() {
        let timer = CFRunLoopTimerCreateWithHandler(
            kCFAllocatorDefault, CFAbsoluteTimeGetCurrent() + Self.stepInterval, Self.stepInterval, 0, 0
        ) { [weak self] _ in
            self?.step()
        }
        CFRunLoopAddTimer(CFRunLoopGetCurrent(), timer, .commonModes)
        self.timer = timer
    }

    private func stopTimer() {
        if let timer { CFRunLoopTimerInvalidate(timer) }
        timer = nil
    }

    private func post(_ phase: MagnifyEncoding.Phase, magnification: Double) {
        guard let proxy,
              let type = MagnifyEncoding.eventType,
              let subtypeField = MagnifyEncoding.subtypeField,
              let magnificationField = MagnifyEncoding.magnificationField,
              let phaseField = MagnifyEncoding.phaseField,
              let event = CGEvent(source: nil)
        else {
            zoomLogger.error("Cannot build magnify event")
            return
        }
        event.type = type
        event.flags = []
        event.location = anchor
        event.setIntegerValueField(subtypeField, value: MagnifyEncoding.subtypeMagnify)
        event.setDoubleValueField(magnificationField, value: magnification)
        event.setIntegerValueField(phaseField, value: phase.rawValue)
        event.tapPostEvent(proxy)
    }
}
