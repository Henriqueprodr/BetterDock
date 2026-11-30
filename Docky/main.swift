//
//  main.swift
//  Docky
//
//  The Docky binary is also `dockyctl`: when invoked through the dockyctl
//  symlink (or as `Docky ctl …`) it runs the command-line tool and exits
//  without starting the app. Otherwise it launches the app as usual
//  (MainMenu.xib instantiates AppDelegate).
//

import AppKit

if let exitCode = DockyCTL.runIfInvoked(arguments: CommandLine.arguments) {
    exit(exitCode)
}

_ = NSApplicationMain(CommandLine.argc, CommandLine.unsafeArgv)
