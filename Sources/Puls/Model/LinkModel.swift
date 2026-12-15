import Foundation
import Observation
import CLink

/// Ableton Link: tempo and bar phase shared over the local network with other Link apps
/// (Ableton Live, Traktor, another Puls, phone apps).
///
/// Who follows whom: while a deck is playing, Puls leads, because a playing track cannot
/// be shifted, so the session takes Puls's tempo and beat. While nothing but the synth,
/// the pads and the sequencer run, Puls follows the session's tempo and walks its own
/// beat counter onto the session's bar.
@Observable
final class LinkModel {
    var enabled: Bool = UserDefaults.standard.bool(forKey: "puls.link") {
        didSet {
            UserDefaults.standard.set(enabled, forKey: "puls.link")
            abl_link_enable(link, enabled)
            first = true
            if !enabled { peers = 0; leading = false; app.mixer.linkOffset = 0; app.mixer.linkFollowing = false }
        }
    }
    private(set) var peers = 0
    /// Puls is setting the beat for the others (a deck is playing).
    private(set) var leading = false
    /// How far Puls's bar is from the session's, in beats; for the screen and the log.
    private(set) var offBy = 0.0

    @ObservationIgnored private let link = abl_link_create(120)
    @ObservationIgnored private let state = abl_link_create_session_state()
    @ObservationIgnored private var app: AppModel { AppModel.shared }
    @ObservationIgnored private var lastLink = 0.0
    @ObservationIgnored private var lastOurs = 0.0
    @ObservationIgnored private var first = true
    @ObservationIgnored private var logged = 0.0
    @ObservationIgnored private let log = ProcessInfo.processInfo.environment["PULS_LINKLOG"] != nil

    func start() { if enabled { abl_link_enable(link, true) } }

    /// Called every frame.
    func tick() {
        guard enabled else { return }
        let mixer = app.mixer
        let count = Int(abl_link_num_peers(link))
        if count != peers { peers = count }
        // What the audio thread is rendering now is heard one output buffer later.
        let latency = Int64(Double(app.io.actualBuffer) / max(1, app.io.sampleRate) * 1_000_000)
        let now = abl_link_clock_micros(link) + latency
        abl_link_capture_app_session_state(link, state)
        var linkBPM = abl_link_tempo(state)
        let ours = Double(mixer.clock.bpm)
        let deckLeads = mixer.masterDeck >= 0
        if leading != deckLeads { leading = deckLeads }
        var changed = false

        // Tempo. On joining a session Puls takes its tempo unless a deck is playing.
        let theirsMoved = abs(linkBPM - lastLink) > 0.005, oursMoved = abs(ours - lastOurs) > 0.005
        if count > 0, theirsMoved || first, !deckLeads {
            app.setManualBPM(linkBPM)
        } else if oursMoved || first || count == 0 || (theirsMoved && deckLeads), ours > 0, abs(ours - linkBPM) > 0.005 {
            abl_link_set_tempo(state, ours, now)
            linkBPM = ours
            changed = true
        }
        first = false
        lastLink = linkBPM
        lastOurs = deckLeads ? ours : (abs(Double(mixer.clock.bpm) - linkBPM) > 0.005 ? linkBPM : ours)

        // Bar phase, four beats to the bar.
        let transport = mixer.transport
        var e = abl_link_phase_at_time(state, now, 4) - transport.truncatingRemainder(dividingBy: 4)
        if e > 2 { e -= 4 } else if e < -2 { e += 4 }
        if abs(e - offBy) > 0.002 { offBy = e }
        if deckLeads || count == 0 {
            // Puls sets the beat: the session (or, alone, whoever joins later) lines up with it.
            mixer.linkOffset = 0
            mixer.linkFollowing = false
            if abs(e) > 0.02 {
                if count > 0 { abl_link_force_beat_at_time(state, transport, now, 4) } else { abl_link_request_beat_at_time(state, transport, now, 4) }
                changed = true
            }
        } else {
            mixer.linkOffset = e
            mixer.linkFollowing = true
        }
        if changed { abl_link_commit_app_session_state(link, state) }

        if log, CFAbsoluteTimeGetCurrent() - logged > 0.5 {
            logged = CFAbsoluteTimeGetCurrent()
            print(String(format: "link: peers %d, tempo %.2f (ours %.2f), bar off by %+.3f beats, %@", count, linkBPM, ours, e, deckLeads ? "leading (deck)" : (count == 0 ? "alone" : "following")))
            fflush(stdout)
        }
    }

    /// A stand-in for another Link app, for testing: joins, reports what it sees, changes the tempo, leaves.
    static func probe(setTempo: Double?) -> Int32 {
        let link = abl_link_create(100)
        let state = abl_link_create_session_state()
        abl_link_enable(link, true)
        var waited = 0.0
        while abl_link_num_peers(link) == 0 && waited < 6 { Thread.sleep(forTimeInterval: 0.1); waited += 0.1 }
        Thread.sleep(forTimeInterval: 1.0)
        abl_link_capture_app_session_state(link, state)
        print(String(format: "probe: peers %d, tempo %.2f, bar phase %.3f", Int(abl_link_num_peers(link)), abl_link_tempo(state),
                     abl_link_phase_at_time(state, abl_link_clock_micros(link), 4)))
        if let bpm = setTempo {
            abl_link_set_tempo(state, bpm, abl_link_clock_micros(link))
            abl_link_commit_app_session_state(link, state)
            Thread.sleep(forTimeInterval: 2.5)
            abl_link_capture_app_session_state(link, state)
            print(String(format: "probe: set %.2f, session now %.2f, bar phase %.3f", bpm, abl_link_tempo(state),
                         abl_link_phase_at_time(state, abl_link_clock_micros(link), 4)))
        }
        let ok = abl_link_num_peers(link) > 0
        abl_link_enable(link, false)
        return ok ? 0 : 1
    }
}
