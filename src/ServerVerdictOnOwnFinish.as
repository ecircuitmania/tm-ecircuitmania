enum ServerVerdict {
    // The client backup is used; noVerdictReason says why.
    None,
    Confirmed,
    Rejected
}

// Other players' results reach this client from the server, so they are already the server's. The plugin
// runner's own car is this client's own simulation: the server corrects its times, but a finish that reached
// the server after the finish timeout isn't corrected, just not counted, so it still shows here. That decision
// only reaches this client through the runner's score record, as round points (it carries no times in the
// modes tested).
//
// So the plugin runner's finish is checked against score records. While the runner is still racing, 500 ms
// after the first other finish, their "not finished" round points and PrevRaceTimes are sampled. A change from
// that sample before the score commit confirms the finish; no change by the commit means rejected. With no
// sample (the runner finished first or alone, so can't have been timed out) or no commit seen, there's no
// verdict and the client backup is used. Knockout writes no round points, so a driving runner's finish there
// is never verified.
class ServerVerdictOnOwnFinish {
    // Gives the server's update time to reach this client.
    uint SampleDelayMs = 500;
    uint firstOtherFinishAt = 0;
    // The runner's "not finished" values, e.g. 0 round points in Throttle Cup, -20 in Throttle reverse cup.
    bool haveSample = false;
    int sampledRoundPoints = 0;
    string sampledPreviousRaceTimes;
    bool serverConfirmed = false;
    string noVerdictReason;

    // NoteOtherFinish is called when another player's finish in this round is seen.
    void NoteOtherFinish() {
        if (firstOtherFinishAt == 0) firstOtherFinishAt = Time::Now;
    }

    // SampleBaseline is called every Active frame while the runner is racing this round.
    void SampleBaseline(const MLFeed::PlayerCpInfo_V4@ runner) {
        if (haveSample || runner.IsFinished) return;
        if (firstOtherFinishAt == 0 || Time::Now - firstOtherFinishAt < SampleDelayMs) return;
        auto score = GetServerScore(runner);
        if (score is null) return;
        sampledRoundPoints = score.RoundPoints;
        sampledPreviousRaceTimes = PreviousRaceTimesText(score);
        haveSample = true;
    }

    void WatchForConfirmation(const MLFeed::PlayerCpInfo_V4@ runner) {
        if (!haveSample || serverConfirmed) return;
        auto score = GetServerScore(runner);
        if (score !is null) serverConfirmed = ServerConfirms(score.RoundPoints, PreviousRaceTimesText(score));
    }

    bool ServerConfirms(int roundPoints, const string&in previousRaceTimes) {
        // Round points of 0 are the commit resetting them, not a confirmation; PrevRaceTimes can still hold an earlier round's times.
        return (roundPoints != sampledRoundPoints && roundPoints != 0)
            || (previousRaceTimes.Length > 0 && previousRaceTimes != sampledPreviousRaceTimes);
    }

    ServerVerdict Decide(bool scoreCommitSeen) {
        if (serverConfirmed) return ServerVerdict::Confirmed;
        if (!haveSample) noVerdictReason = "no sample: the plugin runner finished first, alone, or within 500 ms of the first other finish"; else if (!scoreCommitSeen) noVerdictReason = "the server's score commit wasn't seen"; else return ServerVerdict::Rejected;
        return ServerVerdict::None;
    }
}
