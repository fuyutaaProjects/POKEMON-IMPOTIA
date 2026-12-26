# Zenith plugin - loads the fangame-editable content (trainer roster, dialogue pools, Pokemon/
# move blacklists) from plain JSON files under Data/configs/plugins/, instead of hardcoding them
# in Ruby. A fangame creator can add/remove/reword trainers, tags, dialogue lines and blacklist
# entries just by editing these files with any text editor - no Ruby knowledge needed:
#   - Data/configs/plugins/zenith_trainers.json  - one entry per trainer (name/tag/battler/charset)
#   - Data/configs/plugins/zenith_dialogues.json  - dialogue pools per tag + shared assistant/
#     announce lines. A "tag" is nothing more than a key in this file - inventing a brand new one
#     (and pointing trainers at it in zenith_trainers.json) needs no code change at all.
#   - Data/configs/plugins/zenith_blacklist.json  - Pokemon db_symbols and move db_symbols to
#     never generate.
#   - Data/configs/plugins/zenith_shop.json  - the ZP shop catalog (battle_items, each entry
#     {item: db_symbol, price: Integer}). Add/remove an item or change its price with no code
#     change - see Zenith::Shop (40 Logic/105 Shop.rb) for how it's sold.
# Numeric tuning (level cap, EV curve, ZP rewards...) stays in Configs.zenith (zenith_config.json,
# see 001 Config.rb) - that one already goes through PSDK's own Configs framework since it's a
# flat set of scalar settings, unlike the structured lists/hashes handled here.
module Zenith
  module Content
    CONFIG_DIR = File.join('Data', 'configs', 'plugins')
    TRAINERS_FILE = File.join(CONFIG_DIR, 'zenith_trainers.json')
    DIALOGUES_FILE = File.join(CONFIG_DIR, 'zenith_dialogues.json')
    BLACKLIST_FILE = File.join(CONFIG_DIR, 'zenith_blacklist.json')
    SHOP_FILE = File.join(CONFIG_DIR, 'zenith_shop.json')

    module_function

    # @return [Array<Hash>] one entry per trainer: {name:, tag:, battler:, charset:} (all Symbol
    #   except name/battler/charset which are Strings - tag is a Symbol so it works as a Hash key
    #   into #dialogues_for exactly like the old hardcoded TrainerData::DIALOGUES did)
    def trainers
      @trainers ||= load_trainers
    end

    # @param tag [Symbol, String]
    # @param pool [Symbol, String] :intro, :defeat or :victory
    # @return [Array<String>] empty if the tag/pool doesn't exist (a typo in the JSON shouldn't
    #   crash a whole tournament, just silently skip that line - validated separately, see
    #   #validate!)
    def dialogue_pool(tag, pool)
      dialogues.dig('tags', tag.to_s, pool.to_s) || []
    end

    # A player-facing text of zenith_dialogues.json "ui_texts" (menus, prompts, labels), with
    # `[Name]` placeholders replaced from `vars` - every text the plugin shows that is not one of the
    # random dialogue pools (2026-09-23, previously hard-coded in the scripts).
    # @param key [Symbol, String]
    # @param vars [Hash{Symbol, String => Object}]
    # @return [String] "[texte manquant : key]" if the key is missing (also reported by the validator)
    def text(key, vars = {})
      raw = (dialogues['ui_texts'] || {})[key.to_s]
      raw = "[texte manquant : #{key}]" unless raw.is_a?(String)
      vars.each { |name, value| raw = raw.gsub("[#{name}]", value.to_s) }
      return raw
    end

    # A scripted conversation of zenith_dialogues.json: an array of {"who" => "orga"|"assist"|"narration",
    # "text" => "..."} (Organisateur first meeting, registration lines...).
    # @param key [Symbol, String]
    # @return [Array<Hash{Symbol => String}>]
    def scripted_lines(key)
      lines = dialogues[key.to_s]
      return [] unless lines.is_a?(Array)

      return lines.filter_map do |entry|
        next unless entry.is_a?(Hash) && entry['text'].is_a?(String)

        {who: entry['who'].to_s, text: entry['text']}
      end
    end

    # @return [Array<String>]
    def announce_lines
      dialogues['announce_lines'] || []
    end

    # Lines the Assistante says when announcing a challenger, for a given format: the format's own
    # pool ("format_announce_lines") if it has one, else the shared "announce_lines".
    # @param format_key [Symbol] see Zenith::Format
    # @return [Array<String>]
    def announce_lines_for(format_key)
      own = (dialogues['format_announce_lines'] || {})[format_key.to_s]
      return own.is_a?(Array) && !own.empty? ? own : announce_lines
    end

    # Assistante's presentation of the tournament on a fresh start, per format.
    # @param format_key [Symbol]
    # @return [Array<String>]
    def format_presentation_lines(format_key)
      return (dialogues['format_presentation_lines'] || {})[format_key.to_s] || []
    end

    # Organisateur's rules explanation ("Regles du tournoi"), per format.
    # @param format_key [Symbol]
    # @return [Array<String>]
    def format_rules_lines(format_key)
      return (dialogues['format_rules_lines'] || {})[format_key.to_s] || []
    end

    # @return [Array<String>]
    def assistant_heal_lines
      dialogues['assistant_heal_lines'] || []
    end

    # @return [Array<String>]
    def assistant_pause_lines
      dialogues['assistant_pause_lines'] || []
    end

    # @return [Array<String>]
    def assistant_defeat_lines
      dialogues['assistant_defeat_lines'] || []
    end

    # @return [Array<String>]
    def assistant_continue_choice_lines
      dialogues['assistant_continue_choice_lines'] || []
    end

    # @return [Array<String>]
    def organizer_tangent_lines
      dialogues['organizer_tangent_lines'] || []
    end

    # @return [Array<String>]
    def assistant_tangent_reply_lines
      dialogues['assistant_tangent_reply_lines'] || []
    end

    # @return [Array<String>]
    def organizer_blame_single_lines
      dialogues['organizer_blame_single_lines'] || []
    end

    # @return [Array<String>]
    def organizer_blame_repeated_lines
      dialogues['organizer_blame_repeated_lines'] || []
    end

    # After a defeat, the Assistante's reminder about the shop ("[ZP]" = current ZP, "[Objet]" = an
    # item the player can afford).
    # @return [Array<String>]
    def assistant_shop_hint_lines
      dialogues['assistant_shop_hint_lines'] || []
    end

    # @return [Array<Hash>] one entry per sellable battle item: {item: Symbol, price: Integer}
    def shop_battle_items
      shop_entries('battle_items')
    end

    # @param db_symbol [Symbol, String]
    # @return [Boolean]
    def pokemon_blacklisted?(db_symbol)
      blacklist['pokemon'].include?(db_symbol.to_s)
    end

    # @param db_symbol [Symbol, String]
    # @return [Boolean]
    def move_blacklisted?(db_symbol)
      blacklist['moves'].include?(db_symbol.to_s)
    end

    # Forces every file to be re-read from disk on next access - handy for iterating on content
    # without rebuilding the plugin (this file is pure data loading, not part of the plugin's
    # Ruby logic, but a JSON edit still needs a fresh game boot to be picked up like any other
    # Data/ file; #reload! exists mainly for tooling/tests).
    def reload!
      @trainers = @dialogues = @blacklist = @shop = nil
    end

    # Logs a warning (never raises) for anything that looks wrong, so a fangame creator's typo
    # degrades gracefully instead of crashing a whole Zenith run:
    #   - a trainer's tag has no matching entry in zenith_dialogues.json
    #   - a trainer's battler/charset graphic file doesn't exist on disk
    # Call once (e.g. from a debug/dev entry point) - not called automatically on every boot to
    # avoid slowing down startup or spamming the log for a released game.
    def validate!
      trainers.each do |trainer|
        tag = trainer[:tag]
        if dialogue_pool(tag, :intro).empty?
          log_error("Zenith::Content - trainer '#{trainer[:name]}' uses tag '#{tag}' which has no dialogues in #{DIALOGUES_FILE}")
        end
        battler_path = File.join('graphics', 'battlers', "#{trainer[:battler]}_big.png")
        log_error("Zenith::Content - trainer '#{trainer[:name]}' battler graphic not found: #{battler_path}") unless File.exist?(battler_path)
        charset_path = File.join('graphics', 'characters', "#{trainer[:charset]}.png")
        log_error("Zenith::Content - trainer '#{trainer[:name]}' charset graphic not found: #{charset_path}") unless File.exist?(charset_path)
      end
    end

    def dialogues
      @dialogues ||= load_json(DIALOGUES_FILE, default: {})
    end

    def blacklist
      @blacklist ||= load_json(BLACKLIST_FILE, default: { 'pokemon' => [], 'moves' => [] })
    end

    def shop
      @shop ||= load_json(SHOP_FILE, default: { 'battle_items' => [] })
    end

    # @param key [String] 'battle_items' or 'evolution_stones'
    # @return [Array<Hash>] {item:, price:, description:}
    def shop_entries(key)
      (shop[key] || []).map do |entry|
        { item: entry['item'].to_sym, price: entry['price'].to_i, description: entry['description'].to_s }
      end
    end

    def load_trainers
      load_json(TRAINERS_FILE, default: []).map do |entry|
        {
          name: entry['name'],
          tag: entry['tag'].to_sym,
          battler: entry['battler'],
          charset: entry['charset']
        }
      end
    end

    def load_json(path, default:)
      return default unless File.exist?(path)

      JSON.parse(File.read(path, encoding: 'UTF-8'))
    rescue StandardError => e
      log_error("Zenith::Content failed to load #{path}: #{e.message}")
      return default
    end
  end
end
