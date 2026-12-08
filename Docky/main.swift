//
//  main.swift
//  Docky
//
//  The Docky binary is also `betterdock`: when invoked through the betterdock
//  symlink (or as `Docky ctl …`) it runs the command-line tool and exits
//  without starting the app. Otherwise it launches the app as usual
//  (MainMenu.xib instantiates AppDelegate).
//

import AppKit

if let exitCode = DockyCTL.runIfInvoked(arguments: CommandLine.arguments) {
    exit(exitCode)
}

_ = NSApplicationMain(CommandLine.argc, CommandLine.unsafeArgv)
