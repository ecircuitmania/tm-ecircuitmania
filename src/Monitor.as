enum RaceState {
    NoMap,
    // Invalid game time, intro ui seq, warmup, etc.
    NoRound_or_Warmup,
    // EndRound, UISequence
    EndRound_or_Similar,
    // Playing, Finish, ppl are racing
    Active,
    Podium
}

// Kept outside the monitor, so restarting monitoring doesn't renumber the map's rounds.
int mapRoundsEnded = 0;

// ResetMapRounds restarts the round count when a new map loads.
void ResetMapRounds() {
    mapRoundsEnded = 0;
}

class RaceMonitor {
    uint lastMapMwId = uint(-1);
    bool KeepRunning = true;
    RaceState currState = RaceState::NoMap;
    string matchId;
    string apiKey;
    // The round being raced, from going Active until its EndRound. Null between rounds.
    RoundTracker@ roundTracker;

    RaceMonitor(const string &in matchId, const string &in apiKey) {
        this.matchId = matchId;
        this.apiKey = apiKey;
    }

    ~RaceMonitor() {
        Shutdown();
    }

    void Shutdown() {
        KeepRunning = false;
    }

    // Update moves the monitor between race states and watches the round while it is active.
    void Update() {
        if (NewMapThisFrame) OnNewMap();
        auto newState = CalcState();
        if (newState != currState) {
            UpdateState(currState, newState);
        }
        auto raceData = MLFeed::GetRaceData_V4();
        // A round interrupted by a warmup never ends.
        if (raceData.WarmupActive && roundTracker !is null) {
#if DEV
            DevTraceRoundDropped(roundTracker, "warmup started");
#endif
            @roundTracker = null;
        }
        if (currState == RaceState::Active) {
            roundTracker.WatchRace(raceData);
        }
    }

    // OnNewMap drops the previous map's unfinished round.
    void OnNewMap() {
        @roundTracker = null;
        // Racing on the new map then starts its first round, even if the state was already Active.
        currState = RaceState::NoMap;
    }

    RaceState CalcState() {
        if (!IsPgLoaded) return RaceState::NoMap;
        auto rd = MLFeed::GetRaceData_V4();
        if (rd.Rules_StartTime < 0 || (rd.Rules_EndTime > 0 && rd.Rules_StartTime >= rd.Rules_EndTime)) return RaceState::NoRound_or_Warmup;
        if (rd.WarmupActive) return RaceState::NoRound_or_Warmup;
        auto app = cast<CGameManiaPlanet>(GetApp());
        if (app.CurrentPlayground.GameTerminals.Length == 0) return RaceState::NoRound_or_Warmup;
        auto seq = int(app.CurrentPlayground.GameTerminals[0].UISequence_Current);
        if (IsEndRoundUISeq(seq)) return RaceState::EndRound_or_Similar;
        if (IsPlayingUISeq(seq)) return RaceState::Active;
        if (IsPodiumUISeq(seq)) return RaceState::Podium;
        return RaceState::NoRound_or_Warmup;
    }


    void UpdateState(RaceState old, RaceState new) {
#if DEV
        DevTraceState(this, old, new);
#endif
        currState = new;
        switch (new) {
            case RaceState::NoMap: return;
            case RaceState::NoRound_or_Warmup: {
                OnWarmup(old);
                return;
            }
            case RaceState::EndRound_or_Similar: {
                OnEndRound(old);
                return;
            }
            case RaceState::Active: {
                OnGoingActive(old);
                return;
            }
            case RaceState::Podium: {
                OnPodium(old);
                return;
            }
        }
    }

    void OnWarmup(RaceState prior) {
        Dev_Notify("OnWarmup, prior: " + tostring(prior));
    }

    // OnGoingActive starts tracking a round, unless racing resumed within one, such as after a brief blip.
    void OnGoingActive(RaceState prior) {
        Dev_Notify("OnGoingActive, prior: " + tostring(prior));
        if (roundTracker !is null) return;
        @roundTracker = RoundTracker();
    }

    // OnEndRound numbers the round that just ended and reports it.
    void OnEndRound(RaceState prior) {
        Dev_Notify("OnEndRound, prior: " + tostring(prior));
        if (roundTracker is null) return;
        mapRoundsEnded++;
        // Captured now, so the report can't pick up the next round's or map's values.
        roundTracker.number = mapRoundsEnded;
        roundTracker.mapUid = mapUid;
        roundTracker.timestamp = Time::Stamp;
#if DEV
        DevTraceEndRound(roundTracker);
#endif
        startnew(CoroutineFuncUserdata(ReportRound), roundTracker);
        @roundTracker = null;
    }

    void OnPodium(RaceState prior) {
        Dev_Notify("OnPodium, prior: " + tostring(prior));
    }



    uint RoundEndMsgs_Sent = 0;
    uint RoundEndMsgs_Succeeded = 0;
    uint RoundEndMsgs_Failed = 0;

    uint lastReqStatus = 0;
    string lastSuccessMsg = "";
    string lastError = "";

    // ReportRound sends an ended round's ranked results to ECM.
    void ReportRound(ref@ endedRoundReference) {
        RoundTracker@ endedRound = cast<RoundTracker>(endedRoundReference);
        endedRound.ReadResults();
        auto rankedResults = endedRound.RankedResults();
        auto payload = MakeRoundEndPayload(rankedResults, endedRound.number, endedRound.mapUid, endedRound.timestamp);
#if DEV
        DevTraceRoundReport(endedRound, rankedResults, payload);
#endif
        RoundEndMsgs_Sent++;
        ECMResponse@ response = AddOnEndRoundReq(apiKey, matchId, Json::Write(payload));
        if (response.success) {
            RoundEndMsgs_Succeeded++;
            lastSuccessMsg = response.message;
        } else {
            RoundEndMsgs_Failed++;
            lastError = response.message;
        }
    }


    void DrawWindowInner() {
        UI::AlignTextToFramePadding();
        UI::Text("Running Monitor");
        UI::Separator();
        feedHealth.DrawBanner();
        DrawCurrentState();
        UI::Separator();
        UI::PushStyleColor(UI::Col::Header, vec4(0.260f, 0.590f, 0.980f, 0.304f) * .5);
        if (UI::CollapsingHeader("API Requests Info")) {
            DrawRequestsInfo();
        }
        UI::PopStyleColor();
    }

    void DrawRequestsInfo() {
        UI::Text("Rounds Ended On This Map: " + mapRoundsEnded);
        UI::Text("RoundEnd Messages Sent: " + RoundEndMsgs_Sent);
        UI::Text("RoundEnd Messages Succeeded: " + RoundEndMsgs_Succeeded);
        UI::Text("RoundEnd Messages Failed: " + RoundEndMsgs_Failed);
        UI::Text("Last Request Status: " + lastReqStatus);
        UI::Text("Last Success Message: " + lastSuccessMsg);
        UI::Text("Last Error: " + lastError);
    }

    void DrawCurrentState() {
        UI::AlignTextToFramePadding();
        UI::Text("Current State: " + tostring(currState));
        UI::AlignTextToFramePadding();
        UI::Text("ECM ID: " + matchId);
        DrawStopMonitoringButton();
    }
}


uint GetMapMwIdValue() {
    auto map = GetApp().RootMap;
    if (map is null) return 0xFFFFFFFF;
    return map.Id.Value;
}



bool IsPlayingUISeq(int seq) {
    return seq == int(CGamePlaygroundUIConfig::EUISequence::Playing)
        || seq == int(CGamePlaygroundUIConfig::EUISequence::Finish);
}

bool IsPodiumUISeq(int seq) {
    return seq == int(CGamePlaygroundUIConfig::EUISequence::Podium);
}

bool IsEndRoundUISeq(int seq) {
    return seq == int(CGamePlaygroundUIConfig::EUISequence::EndRound)
        || seq == int(CGamePlaygroundUIConfig::EUISequence::UIInteraction);
}
