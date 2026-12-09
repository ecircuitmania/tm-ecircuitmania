// Dev-only self-tests, run on plugin load.
#if DEV

// TestRoundResult builds a RoundResult from a comma-separated list of checkpoint times.
RoundResult@ TestRoundResult(const string &in webServicesUserId, int finishTime, const string &in cpTimesCsv, int points = 0) {
    int[] cpTimes;
    if (cpTimesCsv.Length > 0) {
        auto parts = cpTimesCsv.Split(",");
        for (uint i = 0; i < parts.Length; i++) cpTimes.InsertLast(Text::ParseInt(parts[i]));
    }
    return RoundResult(webServicesUserId, webServicesUserId, finishTime, cpTimes, points);
}

// RunRoundResultTests checks round-result ranking and warns about each failure.
void RunRoundResultTests() {
    uint failed = 0;

    // 1. Detection order must not matter: slower player noticed first.
    {
        array<RoundResult@> results;
        results.InsertLast(TestRoundResult("nix", 16700, "11470,16700", 0));
        results.InsertLast(TestRoundResult("dawg", 16070, "4140,16070", 0));
        SortRoundResults(results);
        if (results[0].webServicesUserId != "dawg") { failed++; warn("RoundResult test 1 failed: faster finisher not first"); }
    }
    // 2. Equal finish time: better previous checkpoint wins.
    {
        array<RoundResult@> results;
        results.InsertLast(TestRoundResult("a", 20000, "5000,12000,20000", 0));
        results.InsertLast(TestRoundResult("b", 20000, "5500,11900,20000", 0));
        SortRoundResults(results);
        if (results[0].webServicesUserId != "b") { failed++; warn("RoundResult test 2 failed: previous CP tiebreak"); }
    }
    // 3. Finishers ahead of non-finishers; non-finishers by CPs then time.
    {
        array<RoundResult@> results;
        results.InsertLast(TestRoundResult("dnf2", -1, "5000", 0));
        results.InsertLast(TestRoundResult("dnf1", -1, "5000,9000", 0));
        results.InsertLast(TestRoundResult("fin", 30000, "5000,9000,30000", 0));
        SortRoundResults(results);
        if (results[0].webServicesUserId != "fin" || results[1].webServicesUserId != "dnf1" || results[2].webServicesUserId != "dnf2") { failed++; warn("RoundResult test 3 failed: DNF ordering"); }
    }
    // 4. Full tie falls back to points, then name.
    {
        array<RoundResult@> results;
        results.InsertLast(TestRoundResult("z", 10000, "10000", 5));
        results.InsertLast(TestRoundResult("y", 10000, "10000", 5));
        results.InsertLast(TestRoundResult("x", 10000, "10000", 9));
        SortRoundResults(results);
        if (results[0].webServicesUserId != "x" || results[1].webServicesUserId != "y" || results[2].webServicesUserId != "z") { failed++; warn("RoundResult test 4 failed: points/name tiebreak"); }
    }
    // 5. A DNF that never reached checkpoint 1 ranks after DNFs that did.
    {
        array<RoundResult@> results;
        results.InsertLast(TestRoundResult("afk", -1, "", 0));
        results.InsertLast(TestRoundResult("dnf", -1, "5000", 0));
        results.InsertLast(TestRoundResult("fin", 30000, "5000,30000", 0));
        SortRoundResults(results);
        if (results[0].webServicesUserId != "fin" || results[1].webServicesUserId != "dnf" || results[2].webServicesUserId != "afk") { failed++; warn("RoundResult test 5 failed: 0-checkpoint DNF ordering"); }
    }
    // 6. Which runs count for the round.
    {
        RoundTracker@ tracker = RoundTracker();
        bool passed = !tracker.StartedThisRound(60000);
        tracker.startTime = 1000;
        passed = passed && !tracker.StartedThisRound(500) && tracker.StartedThisRound(1000) && !tracker.StartedThisRound(uint(-1));
        if (!passed) { failed++; warn("RoundResult test 6 failed: runs counted for the round"); }
    }
    // 7. Re-reads only move a run forward, but take corrected times.
    {
        auto finished = TestRoundResult("p", 20000, "5000,20000", 0);
        bool passed = MovesBackwards(finished, TestRoundResult("p", -1, "5000,20000", 0))
            && MovesBackwards(finished, TestRoundResult("p", -1, "5000", 0))
            && !MovesBackwards(finished, TestRoundResult("p", 20130, "5000,20130", 0))
            && !MovesBackwards(TestRoundResult("p", -1, "5000", 0), TestRoundResult("p", -1, "5000,9000", 0));
        if (!passed) { failed++; warn("RoundResult test 7 failed: forward-only reads"); }
    }

    if (failed == 0) print("RoundResult tests: all passed");
    else warn("RoundResult tests: " + failed + " failed");
}
#endif
