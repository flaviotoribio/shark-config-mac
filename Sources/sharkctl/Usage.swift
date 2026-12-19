enum Usage {
    static let text = """
        usage: sharkctl [--mouse <number or id>] [--profile <number>] [--model <name>] [command]

          --mouse picks one of several connected mice, by its number or its id in "list"; the id
          stays the same between runs

          --model is only for a mouse that cannot say which model it is; the tool asks for it

          read                       decoded settings and battery (the default)
          raw                        the raw reports as hex
          battery                    battery level and model
          list                       the connected mice, each with its number and id
          reconnect                  reconnect the mouse or dongle, like replugging it
          polling <hz>               set the polling rate
          polling receiver <hz>      set the rate used with the high-speed receiver
          dpi <stage> <dpi>          set one DPI stage (stage 1 to 8)
          dpi rewrite                write the DPI report back unchanged (a write test)
          power <sleep> <deep> <debounce>
                                     sleep in steps (half minutes on most models), deep sleep in
                                     minutes (1-60), key response in 2 ms steps (2-25)
          sensor <angle snap on|off> <ripple control on|off>
          button <slot> <function>   give a button a function (see "read" for slots)
          button rewrite             write the buttons back unchanged (a write test)
          profile <number>           switch to an on-board profile
          backup <file>              save all profiles and stored macros to a file
          restore <file>             write a saved backup into the mouse
          reset                      put the profile back to factory defaults
          reset all                  put every profile and the lighting back, leaving 1 profile
          macro <slot>               show the macro stored for a button
          macro-set <slot> <times|hold|toggle> <key>[:<ms>] ...
                                     store a macro that taps the keys in turn
          help                       show this list
          version                    show the version
        """
}
