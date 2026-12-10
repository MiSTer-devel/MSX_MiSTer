# BIOS key table extraction: presses every matrix position with every modifier combination
# and logs the bytes the BIOS ISR writes to KEYBUF (FBF0h-FC17h).
set throttle off
set renderer none
set ::bytes {}
set ::out [open $::env(KBD_OUT) w]
proc kb_wp {} { lappend ::bytes [format %02X $::wp_last_value] }
proc ready_bp {} {
    if {$::ready} return
    set ::ready 1
    after time 0.5 start
}
set ::ready 0
if {[info exists ::env(KBD_NOCART)]} {
    # no parking cartridge: at the 3rd BIOS interrupt (hook H.TIMI) move the CPU to an
    # EI / HALT loop in RAM; ROMs that would start later never get control
    set ::nint 0
    proc hijack {} {
        if {$::ready} return
        incr ::nint
        if {$::nint < 3} return
        poke 0xE100 0xFB; poke 0xE101 0x76; poke 0xE102 0x18; poke 0xE103 0xFC
        reg pc 0xE100
        puts $::out "HIJACK"
        ready_bp
    }
    debug set_bp 0xFD9F {} hijack
    after time 60 { if {!$::ready} { puts $::out "ERROR H.TIMI not reached"; close $::out; exit } }
} else {
    debug set_bp 0x4011 {[peek 0x4010] == 0xFB && [peek 0x4012] == 0x18} ready_bp
    after time 60 { if {!$::ready} { puts $::out "ERROR cartridge INIT not reached"; close $::out; exit } }
}

# modifier name -> {row mask}
set ::MOD {SHIFT {6 1} CTRL {6 2} GRAPH {6 4} CAPS {6 8} CODE {6 16}}
proc mods_down {mods} { foreach m $mods { lassign [dict get $::MOD $m] r k; keymatrixdown $r $k } }
proc mods_up   {mods} { foreach m $mods { lassign [dict get $::MOD $m] r k; keymatrixup   $r $k } }
proc flushbuf {} { poke16 0xF3FA [peek16 0xF3F8]; set ::bytes {} }
proc kanast {} { return [peek 0xFCAC] }
proc capst  {} { return [peek 0xFCAB] }

proc start {} {
    debug set_watchpoint write_mem {0xFBF0 0xFC17} {} kb_wp
    puts $::out [format "ID 2B=%02X 2C=%02X 2D=%02X 2E=%02X" [peek 0x2B] [peek 0x2C] [peek 0x2D] [peek 0x2E]]
    puts $::out [format "STATE CAPST=%02X KANAST=%02X KANAMD=%02X" [capst] [kanast] [peek 0xFCAD]]
    # font
    # active font: CGPNT = slot (F91Fh) and address (F920h); firmware may have replaced the ROM font
    set sl [peek 0xF91F]
    set cg [peek16 0xF920]
    set ps [expr {$sl & 3}]
    set ss [expr {($sl & 0x80) ? (($sl >> 2) & 3) : 0}]
    puts $::out [format "CGPNT slot=%02X addr=%04X romfont=%04X" $sl $cg [peek16 0x0004]]
    set f [open "$::env(KBD_OUT).font" wb]
    puts -nonewline $f [debug read_block "slotted memory" [expr {($ps * 4 + $ss) * 0x10000 + $cg}] 2048]
    close $f
    # does CODE lock (kana)?
    set ::capsdef [expr {[capst] != 0}]
    puts $::out "CAPSDEFAULT $::capsdef"
    if {$::capsdef} {
        keymatrixdown 6 8
        after time 0.15 { keymatrixup 6 8; after time 0.15 lockcheck }
    } else { lockcheck }
}
proc lockcheck {} {
    keymatrixdown 6 16
    after time 0.15 { keymatrixup 6 16; after time 0.15 [list lockcheck_done] }
}
proc lockcheck_done {} {
    set ::codelock [expr {[kanast] != 0}]
    puts $::out "CODELOCK $::codelock"
    if {$::codelock} {
        # switch the lock off again
        keymatrixdown 6 16
        after time 0.15 { keymatrixup 6 16; after time 0.15 build }
    } else { build }
}
proc keys {} {
    set l {}
    foreach r {0 1 2 3 4 5 6 7 8 9 10 11} {
        foreach c {0 1 2 3 4 5 6 7} {
            if {$r == 6 && $c < 5} continue
            lappend l [list $r $c]
        }
    }
    return $l
}
proc build {} {
    puts $::out [format "STATE CAPST=%02X KANAST=%02X" [capst] [kanast]]
    set ::tests {}
    if {$::codelock} {
        set combos {{} SHIFT GRAPH {SHIFT GRAPH} CTRL}
    } else {
        set combos {{} SHIFT GRAPH {SHIFT GRAPH} CODE {SHIFT CODE} CTRL}
    }
    foreach m $combos { foreach k [keys] { lappend ::tests [list LAT $m $k] } }
    if {$::codelock} {
        lappend ::tests {TOGGLE CODE}
        foreach m {{} SHIFT} { foreach k [keys] { lappend ::tests [list KANA $m $k] } }
        lappend ::tests {TOGGLE CAPS}
        foreach m {{} SHIFT} { foreach k [keys] { lappend ::tests [list KANACAPS $m $k] } }
        lappend ::tests {TOGGLE CAPS}
        lappend ::tests {TOGGLE CODE}
    }
    lappend ::tests {TOGGLE CAPS}
    foreach m {{} SHIFT} { foreach k [keys] { lappend ::tests [list CAPS $m $k] } }
    lappend ::tests {TOGGLE CAPS}
    set ::ti 0
    set ::phase 1
    set ::empties {}
    set ::deads {}
    next
}
proc next {} {
    if {$::ti >= [llength $::tests]} {
        puts $::out [format "STATE CAPST=%02X KANAST=%02X" [capst] [kanast]]
        if {$::phase == 1 && [info exists ::akey]} {
            # phase 2: which empty positions are dead keys (they change the following 'a')
            set ::phase 2
            set ::tests {}
            foreach e $::empties { lassign $e dm dk; lappend ::tests [list DEAD $dm $dk {} $::akey P] }
            set ::ti 0
            next
            return
        }
        if {$::phase == 2} {
            # phase 3: every confirmed dead key with every key of rows 0-5, plain and with SHIFT
            set ::phase 3
            set ::tests {}
            foreach e $::deads {
                lassign $e dm dk
                foreach m {{} SHIFT} { foreach k [keys] {
                    if {[lindex $k 0] < 6} { lappend ::tests [list DEAD $dm $dk $m $k A] }
                } }
            }
            set ::ti 0
            next
            return
        }
        puts $::out "DONE [machine_info time]"
        close $::out
        exit
    }
    set t [lindex $::tests $::ti]
    incr ::ti
    if {[lindex $t 0] eq "TOGGLE"} {
        set m [lindex $t 1]
        mods_down $m
        after time 0.15 [list tog2 $m]
        return
    }
    if {[lindex $t 0] eq "DEAD"} {
        lassign $t x dm dk m k tag
        mods_down $dm
        after time 0.07 [list d2 $dm $dk $m $k $tag]
        return
    }
    lassign $t mode mods key
    flushbuf
    mods_down $mods
    after time 0.07 [list t2 $mode $mods $key]
}
proc tog2 {m} {
    mods_up $m
    after time 0.15 { puts $::out [format "STATE CAPST=%02X KANAST=%02X" [capst] [kanast]]; next }
}
proc t2 {mode mods key} {
    lassign $key r c
    keymatrixdown $r [expr {1 << $c}]
    after time 0.12 [list t3 $mode $mods $key]
}
proc t3 {mode mods key} {
    lassign $key r c
    keymatrixup $r [expr {1 << $c}]
    after time 0.07 [list t4 $mode $mods $key]
}
proc t4 {mode mods key} {
    lassign $key r c
    mods_up $mods
    set b $::bytes
    puts $::out "K $mode [join $mods +] $r$c [join $b { }]"
    if {$mode eq "LAT" && $mods eq {} && $b eq {61}} { set ::akey $key }
    if {$mode eq "LAT" && [llength $b] == 0 && $r < 6 && $mods ne "CTRL"} { lappend ::empties [list $mods $key] }
    if {[llength $b] == 0 && $r < 6} {
        # possible dead key: a following SPACE shows and clears it
        flushbuf
        keymatrixdown 8 1
        after time 0.12 [list t5 $mode $mods $key]
    } else {
        after time 0.07 next
    }
}
proc t5 {mode mods key} {
    lassign $key r c
    keymatrixup 8 1
    after time 0.1 [list t6 $mode $mods $key]
}
proc t6 {mode mods key} {
    lassign $key r c
    puts $::out "D $mode [join $mods +] $r$c [join $::bytes { }]"
    next
}

# dead key (dm+dk), then key k with modifiers m
proc d2 {dm dk m k tag} {
    lassign $dk r c
    keymatrixdown $r [expr {1 << $c}]
    after time 0.12 [list d3 $dm $dk $m $k $tag]
}
proc d3 {dm dk m k tag} {
    lassign $dk r c
    keymatrixup $r [expr {1 << $c}]
    after time 0.07 [list d4 $dm $dk $m $k $tag]
}
proc d4 {dm dk m k tag} {
    mods_up $dm
    after time 0.07 [list d5 $dm $dk $m $k $tag]
}
proc d5 {dm dk m k tag} {
    flushbuf
    mods_down $m
    after time 0.07 [list d6 $dm $dk $m $k $tag]
}
proc d6 {dm dk m k tag} {
    lassign $k r c
    keymatrixdown $r [expr {1 << $c}]
    after time 0.12 [list d7 $dm $dk $m $k $tag]
}
proc d7 {dm dk m k tag} {
    lassign $k r c
    keymatrixup $r [expr {1 << $c}]
    after time 0.07 [list d8 $dm $dk $m $k $tag]
}
proc d8 {dm dk m k tag} {
    mods_up $m
    set b $::bytes
    if {$tag eq "P"} {
        if {$b ne {61}} { lappend ::deads [list $dm $dk]; puts $::out "DEADKEY [join $dm +] [join $dk {}]" }
    } else {
        puts $::out "DK [join $dm +] [join $dk {}] [join $m +] [join $k {}] [join $b { }]"
    }
    # a dead key followed by a key without an accented form may stay pending: clear with SPACE
    if {[llength $b] == 0} {
        keymatrixdown 8 1
        after time 0.12 { keymatrixup 8 1; after time 0.1 next }
    } else {
        after time 0.07 next
    }
}
