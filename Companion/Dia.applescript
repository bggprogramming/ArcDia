-- ArcLook is an external client of Dia's published scripting dictionary.
-- Arguments are Apple Event data. No script source is made from tab text.
on run argv
    set op to item 1 of argv
    set targetWindow to item 2 of argv
    set pnum to (item 3 of argv) as integer
    set ptitle to item 4 of argv
    set token to item 5 of argv
    set destination to item 6 of argv
    with timeout of 3 seconds
        tell application "/Applications/Dia.app"
            set w to window 1
            set wid to id of w
            if op is not "attach" and op is not "pair" and targetWindow is not wid then return {"other"}
            if (tab layout of w) is not "sidebar" then return {"layout"}
            set names to name of every profile of w
            if (count names) is 0 then return {"private"}
            set cur to index of active profile of w
            if op is "attach" then return {"attached", wid, cur, names}
            if op is "pair" then
                -- Explicit opt-in for exactly two existing regular windows.
                -- No tab data is read from the second window until it is front.
                if (count windows) is not 2 then return {"pair changed"}
                set otherWindow to window 2
                if (tab layout of otherWindow) is not "sidebar" then return {"layout"}
                if (name of every profile of otherWindow) is not names then return {"profiles"}
                set otherID to id of otherWindow
                if (id of window 1) is not wid or otherID is wid then return {"pair changed"}
                return {"attached", wid, cur, names, otherID}
            end if
            if op is "check" or op is "snapshot" or op is "search" then
                set activeID to ""
                try
                    set activeID to id of active tab of w
                end try
                if op is "check" and cur is pnum and activeID is token and item cur of names is ptitle then
                    if (count tabs of profile cur of w) is (destination as integer) then return {"same"}
                end if
                set allRows to {}
                repeat with i from 1 to (count names)
                    if (i is cur) or (op is "search") then
                        set p to profile i of w
                        -- Read complete records in one Apple Event. Separate queries could
                        -- combine one tab's title with the next tab's URL during a switch.
                        set tabRows to properties of every tab of p
                        set {ids, labels, addresses, pinnedFlags, starFlags} to {{}, {}, {}, {}, {}}
                        repeat with anItem in tabRows
                            set thisTab to contents of anItem
                            set end of ids to id of thisTab
                            set end of labels to title of thisTab
                            set end of addresses to URL of thisTab
                            set end of pinnedFlags to isPinned of thisTab
                            set end of starFlags to isFavorite of thisTab
                        end repeat
                        copy {i as integer, ids, labels, addresses, pinnedFlags, starFlags} to end of allRows
                    end if
                end repeat
                if (id of window 1) is not wid or (index of active profile of w) is not cur then return {"again"}
                set finalID to ""
                try
                    set finalID to id of active tab of w
                end try
                if finalID is not activeID then return {"again"}
                return {"ok", wid, cur, names, activeID, allRows}
            end if
            if pnum < 1 or pnum > (count names) then return {"stale"}
            set p to profile pnum of w
            if name of p is not ptitle then return {"stale"}
            if op is "profile" then
                focus p
            else if op is "navigate" then
                if cur is not pnum or token is "" then return {"stale"}
                if not (destination starts with "https://" or destination starts with "http://") then return {"stale"}
                set dest to active tab of w
                if (id of dest) is not token or (id of window 1) is not wid then return {"stale"}
                set URL of dest to destination
            else if op is "new" then
                if cur is not pnum then return {"stale"}
                if not (destination starts with "https://" or destination starts with "http://") then return {"stale"}
                set made to make new tab at end of tabs of p with properties {URL:destination}
                focus made
            else if op is "focus" or op is "close" then
                set ids to id of every tab of p
                repeat with i from 1 to (count ids)
                    if item i of ids is token then
                        set dest to tab i of p
                        if (id of dest) is not token or (id of window 1) is not wid then return {"stale"}
                        if op is "focus" then
                            focus dest
                        else
                            if (isPinned of dest) or (isFavorite of dest) then return {"pinned"}
                            close dest
                        end if
                        return {"done"}
                    end if
                end repeat
                return {"stale"}
            else
                return {"unknown"}
            end if
            return {"done"}
        end tell
    end timeout
end run
