# Zenith plugin - the whole conversation with the Organisateur du Zenith (map108 event), driven from
# Ruby so that EVERY line and menu label comes from zenith_dialogues.json (2026-09-23: they used to be
# baked into the map event's native commands by update_organisateur_names.rb, so changing a word
# meant rebuilding the map).
#
# The map event is now tiny (see update_organisateur_names.rb): it calls `interact`, then branches
# natively on `outcome` to start the arena sequence (which needs native move routes / waits, see
# 103 ArenaSequence.rb):
#   :start  -> a new tournament was registered (format + level chosen, see Zenith::Format)
#   :resume -> the paused tournament goes on
#   nil     -> nothing to start (rules, statistics, abandon, closed the menu)
module Zenith
  module Organizer
    # Switch: the Organisateur has already been met (first-meeting speech done)
    MET_SWITCH = 476
    # Variable: 1 = a tournament is paused (resumable), also read by 103 ArenaSequence.rb
    STATE_VARIABLE = 476

    class << self
      # Outcome of the last #interact, read by the map event's native conditional branches
      # @return [Symbol, nil] :start, :resume or nil
      attr_accessor :outcome
    end

    module_function

    # Single entry point, called from the map event with a native Call Script command.
    def interact
      self.outcome = nil
      if !$game_switches[MET_SWITCH]
        first_meeting
      elsif $game_variables[STATE_VARIABLE] == 1
        paused_conversation
      else
        idle_conversation
      end
    end

    # Called from the map event a moment after the registration lines (a native wait sits between,
    # so the Assistante is visibly walking in): her "follow me" line. Silent in quick mode.
    def follow_me
      return if Zenith::ArenaSequence.quick_mode?

      say_lines(Zenith::Content.scripted_lines(:organizer_follow_lines))
    end

    # ---- conversations ------------------------------------------------------------------------

    # First visit: the introduction speech, then the main menu (the speech's last line is the
    # question shown with the menu).
    def first_meeting
      lines = Zenith::Content.scripted_lines(:organizer_first_meeting)
      question = lines.pop
      say_lines(lines)
      Zenith::ArenaSequence.set_switch(MET_SWITCH, true)
      prompt = question ? speaker_line(question) : Zenith::ArenaSequence.orga_line(text(:menu_prompt))
      main_menu(prompt)
    end

    # A tournament is paused: status, then Continuer / Abandonner / Statistiques / Fermer.
    def paused_conversation
      mode = Zenith::Format.run_label
      Zenith::ArenaSequence.narration_text(text(:resume_status, Mode: mode, Serie: $game_variables[477] - 1))
      prompt = Zenith::ArenaSequence.orga_line(text(:resume_greeting, Mode: mode))
      labels = [text(:resume_menu_continue), text(:resume_menu_abandon), text(:menu_stats), text(:menu_close)]
      case $scene.display_message_and_wait(prompt, 1, *labels)
      when 0
        Zenith::ArenaSequence.set_switch(Zenith::ASSIST_VISIBLE_SWITCH, true)
        self.outcome = :resume
      when 1
        $game_variables[477] = 0 # zenith_classique_palier - streak reset
        $game_variables[STATE_VARIABLE] = 0 # no run in pause anymore
        Zenith::ArenaSequence.orga_text(text(:abandon_line))
      when 2
        Zenith::ArenaSequence.show_statistics
      end
    end

    # No tournament paused: possible blame after a defeat, records reminder, then the main menu.
    def idle_conversation
      Zenith::ArenaSequence.maybe_organizer_blame
      Zenith::ArenaSequence.organizer_status
      main_menu(Zenith::ArenaSequence.orga_line(text(:menu_prompt)))
    end

    # Participer / Regles / Statistiques / Fermer (B = Fermer)
    # @param prompt [String] message shown with the menu
    def main_menu(prompt)
      labels = [text(:menu_start), text(:menu_rules), text(:menu_stats), text(:menu_close)]
      case $scene.display_message_and_wait(prompt, 1, *labels)
      when 0 then start_tournament
      when 1 then Zenith::ArenaSequence.show_rules
      when 2 then Zenith::ArenaSequence.show_statistics
      end
    end

    # "Participer": format + level questions (Zenith::Format), then the talkie-walkie scene (skipped
    # in quick mode) and the Assistante is called (switch on).
    def start_tournament
      return unless Zenith::Format.choose_for_new_run

      say_lines(Zenith::Content.scripted_lines(:organizer_start_lines)) unless Zenith::ArenaSequence.quick_mode?
      Zenith::ArenaSequence.set_switch(Zenith::ASSIST_VISIBLE_SWITCH, true)
      self.outcome = :start
    end

    # ---- helpers ------------------------------------------------------------------------------

    # @param key [Symbol]
    # @return [String]
    def text(key, vars = {})
      return Zenith::Content.text(key, vars)
    end

    # Say a scripted conversation (Content.scripted_lines): one message per entry, in the voice of
    # its "who" (orga / assist / narration).
    # @param lines [Array<Hash>]
    def say_lines(lines)
      lines.each do |entry|
        case entry[:who]
        when 'orga' then Zenith::ArenaSequence.orga_text(entry[:text])
        when 'assist' then Zenith::ArenaSequence.assist_text(entry[:text])
        else Zenith::ArenaSequence.narration_text(entry[:text])
        end
      end
    end

    # @param entry [Hash] one scripted line
    # @return [String] the message string (name box / color included) for that line
    def speaker_line(entry)
      case entry[:who]
      when 'orga' then Zenith::ArenaSequence.orga_line(entry[:text])
      when 'assist' then Zenith::ArenaSequence.assist_line(entry[:text])
      else Zenith::ArenaSequence.narration_line(entry[:text])
      end
    end
  end
end
