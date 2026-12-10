// RoundTracker collects one round's results from MLFeed, from going Active until EndRound. A run counts
// for the round only if it started at or after the round's Rules_StartTime, so warmup runs and runs left
// over from earlier rounds stay out. A player only joins the round with positive evidence of driving, so
// spectators stay out too.
class RoundTracker {
    // Set at EndRound.
    int number = 0;
    string mapUid;
    int64 timestamp = 0;
    // -1 until read. A later one means the round restarted without an end.
    int startTime = -1;
    // Can hold runs from earlier rounds; IsThisRound tells them apart.
    array<RoundEntry@> entries;
    uint[] entryLoginIds;

    // WatchRace adds this round's drivers and reads their latest results. Called every frame while Active.
    void WatchRace(const MLFeed::HookRaceStatsEventsBase_V4@ raceData) {
        if (raceData.Rules_StartTime > startTime) {
            startTime = raceData.Rules_StartTime;
#if DEV
            DevTraceRoundStart(this, raceData);
#endif
        }
        for (uint i = 0; i < raceData.SortedPlayers_Race.Length; i++) {
            auto player = cast<MLFeed::PlayerCpInfo_V4>(raceData.SortedPlayers_Race[i]);
            // Only positive evidence of driving counts, so spectators stay out.
            bool driving = player.IsSpawned || player.CpCount > 0;
            if (!driving || !StartedThisRound(player.StartTime)) continue;
            int index = entryLoginIds.Find(player.LoginMwId.Value);
            if (index < 0) {
                entries.InsertLast(RoundEntry(player));
                entryLoginIds.InsertLast(player.LoginMwId.Value);
                continue;
            }
            auto entry = entries[uint(index)];
            // A rejoin or a restarted round means a new run, but a finish in this round is kept.
            bool newRun = entry.player !is player || entry.runStartTime != player.StartTime;
            if (!newRun || (IsThisRound(entry) && entry.result.Finished)) continue;
            entry.StartRun(player);
        }
        for (uint i = 0; i < entries.Length; i++) {
            entries[i].ReadResult();
            // Only read while the round is Active, so the report sees who was spectating at EndRound.
            if (entries[i].RunIsCurrent) entries[i].spectating = entries[i].player.RequestsSpectate;
        }
    }

    // ReadResults re-reads every entry's result, picking up finishes that arrived after the last Active frame.
    void ReadResults() {
        for (uint i = 0; i < entries.Length; i++) entries[i].ReadResult();
    }

    // StartedThisRound reports whether a run with this start time belongs to the round.
    bool StartedThisRound(uint runStartTime) {
        // MLFeed stores the game's signed start times as uint, so an unset -1 becomes the largest uint: compare as int.
        int runStart = int(runStartTime);
        return startTime >= 0 && runStart >= startTime;
    }

    // IsThisRound reports whether an entry's current run belongs to the round.
    bool IsThisRound(RoundEntry@ entry) {
        return StartedThisRound(entry.runStartTime);
    }

    // RankedResults returns the round's results, ranked for the round-end payload.
    array<RoundResult@>@ RankedResults() {
        array<RoundResult@> results;
        for (uint i = 0; i < entries.Length; i++) {
            auto entry = entries[i];
            if (!IsThisRound(entry)) continue;
            // Switched to spectator before finishing: left out, which ECM counts as a DNF.
            if (entry.spectating && !entry.result.Finished) continue;
            results.InsertLast(entry.result);
        }
        SortRoundResults(results);
        return results;
    }
}

// RoundEntry is one player's latest run. MLFeed stops updating a player who leaves, so a leaver keeps their last state.
class RoundEntry {
    const MLFeed::PlayerCpInfo_V4@ player;
    uint runStartTime;
    RoundResult@ result;
    bool spectating = false;

    RoundEntry(const MLFeed::PlayerCpInfo_V4@ player) {
        StartRun(player);
    }

    // StartRun replaces the entry's run with the player's current one.
    void StartRun(const MLFeed::PlayerCpInfo_V4@ player) {
        @this.player = player;
        runStartTime = player.StartTime;
        @result = null;
    }

    // RunIsCurrent reports whether MLFeed still shows the run this entry holds.
    bool get_RunIsCurrent() {
        return player.StartTime == runStartTime;
    }

    // ReadResult takes the run's latest result from MLFeed, unless it would move the run backwards.
    void ReadResult() {
        if (!RunIsCurrent) return;
        RoundResult@ latest = RoundResultFromPlayer(player);
        if (result !is null && MovesBackwards(result, latest)) {
#if DEV
            DevTraceIgnoredRead(this, latest);
#endif
            return;
        }
        @result = latest;
    }
}

// MovesBackwards reports whether a re-read lost progress. MLFeed's IsFinished depends on the map's checkpoint
// and lap counts, which it can change under a run already read.
bool MovesBackwards(const RoundResult@ kept, const RoundResult@ latest) {
    return latest.cpTimes.Length < kept.cpTimes.Length || (kept.Finished && !latest.Finished);
}
