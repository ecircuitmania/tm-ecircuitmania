// Dev-only tracing.
// Every line is printed to Openplanet.log prefixed with [ECMTRACE] as one JSON object.
//
// Never shipped: the release workflow leaves this file out of the package, so
// call anything declared here only from inside an #if DEV block.
#if DEV

// DevTrace prints one trace event to the log.
void DevTrace(const string &in eventName, Json::Value@ data) {
    data["event"] = eventName;
    data["now"] = Time::Now;
    data["gameTime"] = MLFeed::GameTime;
    print("[ECMTRACE] " + Json::Write(data));
}

[Setting category="Dev" name="Dry run (never send HTTP requests)"]
bool S_DevDryRun = true;

// DevDryRun reports whether the request should be skipped instead of sent to ECM.
bool DevDryRun(const string &in url, const string &in payload) {
    if (S_DevDryRun) {
        print("DRY RUN, not sent: " + url);
        print("Payload: " + payload);
        return true;
    }
    return false;
}

// DevTraceState traces a race state change.
void DevTraceState(RaceMonitor@ monitor, RaceState previousState, RaceState newState) {
    auto traceData = DevRaceJson();
    traceData["from"] = tostring(previousState);
    traceData["to"] = tostring(newState);
    traceData["roundsEnded"] = mapRoundsEnded;
    DevTrace("state", traceData);
}

// DevTraceRoundStart traces every player's run when the round's start time is read.
void DevTraceRoundStart(RoundTracker@ roundTracker, const MLFeed::HookRaceStatsEventsBase_V4@ raceData) {
    auto traceData = Json::Object();
    traceData["roundsEnded"] = mapRoundsEnded;
    traceData["rulesStartTime"] = roundTracker.startTime;
    auto players = Json::Array();
    for (uint i = 0; i < raceData.SortedPlayers_Race.Length; i++) {
        players.Add(DevRunJson(cast<MLFeed::PlayerCpInfo_V4>(raceData.SortedPlayers_Race[i])));
    }
    traceData["players"] = players;
    DevTrace("roundStart", traceData);
}

// DevTraceEndRound traces the round's entries at EndRound, and the players left out of them.
void DevTraceEndRound(RoundTracker@ roundTracker) {
    auto traceData = Json::Object();
    traceData["round"] = roundTracker.number;
    traceData["rulesStartTime"] = roundTracker.startTime;
    auto roster = Json::Array();
    for (uint i = 0; i < roundTracker.entries.Length; i++) {
        auto entry = roundTracker.entries[i];
        auto entryData = DevPlayerJson(entry.player);
        entryData["runStartTime"] = int(entry.runStartTime);
        entryData["thisRound"] = roundTracker.IsThisRound(entry);
        entryData["spectatingAtEndRound"] = entry.spectating;
        roster.Add(entryData);
    }
    traceData["roster"] = roster;
    auto notInRoster = Json::Array();
    auto raceData = MLFeed::GetRaceData_V4();
    for (uint i = 0; i < raceData.SortedPlayers_Race.Length; i++) {
        auto player = cast<MLFeed::PlayerCpInfo_V4>(raceData.SortedPlayers_Race[i]);
        if (roundTracker.entryLoginIds.Find(player.LoginMwId.Value) < 0) notInRoster.Add(DevRunJson(player));
    }
    traceData["notInRoster"] = notInRoster;
    DevTrace("endRound", traceData);
}

// DevRunJson describes the parts of a player's state that decide whether their run counts.
Json::Value@ DevRunJson(const MLFeed::PlayerCpInfo_V4@ player) {
    auto traceData = Json::Object();
    traceData["name"] = player.Name;
    traceData["startTime"] = int(player.StartTime);
    traceData["spawnStatus"] = tostring(player.SpawnStatus);
    traceData["cpCount"] = player.CpCount;
    traceData["requestsSpectate"] = player.RequestsSpectate;
    return traceData;
}

// DevTraceRoundDropped traces a round that ended without an EndRound.
void DevTraceRoundDropped(RoundTracker@ roundTracker, const string &in reason) {
    auto traceData = Json::Object();
    traceData["roundsEnded"] = mapRoundsEnded;
    traceData["rulesStartTime"] = roundTracker.startTime;
    traceData["reason"] = reason;
    DevTrace("roundDropped", traceData);
}

dictionary devIgnoredReadsLogged;

// DevTraceIgnoredRead traces, once per run, a re-read that would have moved the run backwards.
void DevTraceIgnoredRead(RoundEntry@ entry, RoundResult@ ignored) {
    string key = entry.player.Login + "/" + entry.runStartTime;
    if (devIgnoredReadsLogged.Exists(key)) return;
    devIgnoredReadsLogged[key] = true;
    auto traceData = DevPlayerJson(entry.player);
    traceData["keptCpCount"] = entry.result.cpTimes.Length;
    traceData["keptFinishTime"] = entry.result.finishTime;
    traceData["ignoredCpCount"] = ignored.cpTimes.Length;
    traceData["ignoredFinishTime"] = ignored.finishTime;
    DevTrace("ignoredRead", traceData);
}

// DevTraceRoundReport traces a round's entries, its ranking and the payload sent for it.
void DevTraceRoundReport(RoundTracker@ roundTracker, array<RoundResult@>@ rankedResults, Json::Value@ payload) {
    auto traceData = Json::Object();
    traceData["round"] = roundTracker.number;
    traceData["rulesStartTime"] = roundTracker.startTime;

    auto roster = Json::Array();
    for (uint i = 0; i < roundTracker.entries.Length; i++) {
        auto entry = roundTracker.entries[i];
        auto entryData = Json::Object();
        entryData["name"] = entry.player.Name;
        entryData["runStartTime"] = int(entry.runStartTime);
        entryData["thisRound"] = roundTracker.IsThisRound(entry);
        entryData["spectatingAtEndRound"] = entry.spectating;
        entryData["cpCount"] = entry.result.cpTimes.Length;
        entryData["finishTime"] = entry.result.finishTime;
        roster.Add(entryData);
    }
    traceData["roster"] = roster;

    auto ranked = Json::Array();
    for (uint i = 0; i < rankedResults.Length; i++) {
        auto rankedEntry = Json::Object();
        rankedEntry["position"] = int(i + 1);
        rankedEntry["name"] = rankedResults[i].name;
        rankedEntry["finishTime"] = rankedResults[i].finishTime;
        rankedEntry["cpCount"] = rankedResults[i].cpTimes.Length;
        ranked.Add(rankedEntry);
    }
    traceData["ranked"] = ranked;
    traceData["payload"] = payload;
    DevTrace("roundReport", traceData);
}

// DevPlayerJson describes a player's state as MLFeed shows it.
Json::Value@ DevPlayerJson(const MLFeed::PlayerCpInfo_V4@ player) {
    auto traceData = Json::Object();
    traceData["login"] = player.Login;
    traceData["name"] = player.Name;
    traceData["webServicesUserId"] = player.WebServicesUserId;
    traceData["cpCount"] = player.CpCount;
    traceData["lastCpTime"] = player.LastCpTime;
    traceData["isFinished"] = player.IsFinished;
    traceData["spawnStatus"] = tostring(player.SpawnStatus);
    traceData["startTime"] = int(player.StartTime);
    traceData["raceRank"] = player.RaceRank;
    traceData["mlFeedRoundPoints"] = player.RoundPoints;
    traceData["mlFeedPoints"] = player.Points;
    traceData["requestsSpectate"] = player.RequestsSpectate;
    auto cpTimes = Json::Array();
    auto feedCpTimes = player.CpTimes;
    for (uint i = 0; i < feedCpTimes.Length; i++) cpTimes.Add(feedCpTimes[i]);
    traceData["cpTimes"] = cpTimes;
    return traceData;
}

// DevRaceJson describes the round as MLFeed and the UI sequence show it.
Json::Value@ DevRaceJson() {
    auto raceData = MLFeed::GetRaceData_V4();
    auto traceData = Json::Object();
    traceData["rulesStartTime"] = raceData.Rules_StartTime;
    traceData["rulesEndTime"] = raceData.Rules_EndTime;
    traceData["rulesGameTime"] = raceData.Rules_GameTime;
    traceData["warmup"] = raceData.WarmupActive;
    traceData["cpCount"] = raceData.CpCount;
    traceData["lapCount"] = raceData.LapCount;
    traceData["lapsNumber"] = raceData.LapsNb;
    traceData["cpsToFinish"] = raceData.CPsToFinish;
    traceData["map"] = mapUid;
    auto game = cast<CGameManiaPlanet>(GetApp());
    if (game.CurrentPlayground !is null && game.CurrentPlayground.GameTerminals.Length > 0) {
        traceData["uiSequence"] = tostring(game.CurrentPlayground.GameTerminals[0].UISequence_Current);
    }
    return traceData;
}
#endif
