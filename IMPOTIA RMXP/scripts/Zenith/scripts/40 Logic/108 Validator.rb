# Zenith plugin - configuration check (2026-09-23). A JSON typo (a missing comma...) used to make a
# whole file silently empty; this validator reads every Zenith config file itself and reports, in
# clear French, everything that looks wrong:
#   - a JSON file that does not parse (with the parser's own message)
#   - a setting with a value out of its range, an unknown setting, arrays of different lengths
#   - an unknown item in the shop / held item pool, an unknown Pokemon or move in the blacklists
#   - a trainer whose battler/charset image or dialogue tag is missing
#   - a missing text or dialogue pool the game needs
#
# It runs automatically ONCE per launch in debug mode (first map frame: a message + the file
# zenith_config_check.txt at the project root + the game log) and from the debug menu
# ("Verifier la configuration"). Nothing here ever changes a setting or crashes the game.
require 'json'

module Zenith
  module Validator
    Problem = Struct.new(:severity, :where, :message) do
      def to_s
        "[#{severity == :error ? 'ERREUR' : 'ATTENTION'}] #{where} : #{message}"
      end
    end

    REPORT_FILE = 'zenith_config_check.txt'

    # setting => [min, max] (integers)
    RANGES = {
      tier_count: [1, 999], level_cap: [1, 100], level_cap_high: [1, 100], ev_total_max: [0, 510],
      ai_tier_min: [0, 20], ai_tier_max: [0, 20], full_evolution_tier: [1, 999],
      held_item_chance_max: [0, 100], zp_reward_min: [0, 1_000_000], zp_reward_max: [0, 1_000_000],
      pause_every: [0, 999], organizer_tangent_chance: [0, 100], organizer_blame_chance: [0, 100],
      shop_hint_chance: [0, 100], min_attacking_moves: [0, 4], ev_offensive_share: [0, 100],
      organizer_color: [0, 99], assistant_color: [0, 99], narration_color: [0, 99], trainer_color: [0, 99]
    }.freeze

    # Every "ui_texts" key the scripts ask for (missing ones show as "[texte manquant : ...]").
    REQUIRED_TEXTS = %w[
      organizer_name assistant_name format_label_classic format_label_double cancel back level_option
      format_prompt level_prompt not_enough_pokemon level_warning level_warning_more level_confirm_prompt
      level_confirm_yes level_confirm_no level_declined lead_prompt lead_and lead_yes lead_no lead_declined
      menu_prompt menu_start menu_rules menu_stats menu_close resume_menu_continue resume_menu_abandon
      abandon_line resume_status resume_greeting organizer_status records_separator rules_prompt stats_title
      stats_line stats_paused stats_zp continue_prompt continue_continue continue_pause continue_quick
      quick_on quick_off resume_welcome quick_defeat tangent_intro zp_label shop_not_enough shop_buy
      shop_quantity_prompt shop_confirm shop_done shop_bag_full
    ].freeze

    # Random dialogue pools that must not be empty
    REQUIRED_POOLS = %w[
      announce_lines assistant_heal_lines assistant_pause_lines assistant_defeat_lines
      assistant_continue_choice_lines organizer_tangent_lines assistant_tangent_reply_lines
      organizer_blame_single_lines organizer_blame_repeated_lines assistant_shop_hint_lines
    ].freeze

    STAT_NAMES = %w[hp atk dfe spd ats dfs].freeze

    class << self
      # @return [Array<Problem>] problems found by the last #run
      attr_reader :problems
    end

    module_function

    # Runs every check.
    # @return [Array<Problem>]
    def run
      @problems = []
      config = check_config
      check_config_values(config) if config
      check_trainers
      check_dialogues
      check_shop
      check_blacklist
      return @problems
    end

    # Report once per launch, in debug mode only: log + report file. Returns the problems (empty if
    # nothing to report or already done).
    # @return [Array<Problem>]
    def report_once
      return [] if @reported

      @reported = true
      return [] unless PSDK_CONFIG.debug?

      return report
    end

    # Runs the checks, logs each problem and writes REPORT_FILE (deleted when all is fine).
    # @return [Array<Problem>]
    def report
      problems = run
      problems.each { |problem| log_error("Zenith::Validator - #{problem}") }
      if problems.empty?
        File.delete(REPORT_FILE) if File.exist?(REPORT_FILE)
      else
        File.write(REPORT_FILE, "Verification de la configuration Zenith\n\n#{problems.join("\n")}\n")
      end
      return problems
    end

    # Short French summary shown in a message window.
    # @param problems [Array<Problem>]
    # @return [String]
    def summary(problems)
      return 'Configuration Zenith : aucun probleme.' if problems.empty?

      errors = problems.count { |problem| problem.severity == :error }
      head = "Configuration Zenith : #{errors} erreur(s), #{problems.size - errors} avertissement(s) (detail dans #{REPORT_FILE})."
      return ([head] + problems.first(4).map(&:to_s)).join("\n")
    end

    # ---- checks -------------------------------------------------------------------------------

    def add(severity, where, message)
      @problems << Problem.new(severity, where, message)
    end

    # Reads and parses a JSON file, reporting a missing/invalid file.
    # @return [Object, nil] parsed data, nil if unusable
    def read_json(path)
      unless File.exist?(path)
        add(:error, path, 'fichier introuvable')
        return nil
      end

      return JSON.parse(File.read(path, encoding: 'UTF-8'))
    rescue JSON::ParserError => e
      add(:error, path, "JSON invalide (virgule ou guillemet manquant ?) - #{e.message.lines.first.to_s.strip[0, 160]}")
      return nil
    end

    def check_config
      path = File.join(Zenith::Content::CONFIG_DIR, 'zenith_config.json')
      data = read_json(path)
      return nil unless data.is_a?(Hash)

      known = Configs::Project::Zenith.public_instance_methods(false).map(&:to_s).select { |name| name.end_with?('=') }.map { |name| name.chomp('=') }
      data.each_key do |key|
        add(:error, path, "reglage inconnu \"#{key}\" (faute de frappe ? le jeu refusera de charger ce fichier)") unless known.include?(key)
      end
      return data
    end

    def check_config_values(data)
      where = 'zenith_config.json'
      RANGES.each do |key, (min, max)|
        next unless data.key?(key.to_s)

        value = data[key.to_s]
        add(:error, where, "\"#{key}\" doit etre un nombre entre #{min} et #{max} (valeur actuelle : #{value.inspect})") unless value.is_a?(Numeric) && value.between?(min, max)
      end
      add(:warning, where, '"level_cap" est superieur a "level_cap_high"') if data['level_cap'].is_a?(Numeric) && data['level_cap_high'].is_a?(Numeric) && data['level_cap'] > data['level_cap_high']
      add(:warning, where, '"ai_tier_min" est superieur a "ai_tier_max"') if data['ai_tier_min'].is_a?(Numeric) && data['ai_tier_max'].is_a?(Numeric) && data['ai_tier_min'] > data['ai_tier_max']
      add(:warning, where, '"zp_reward_min" est superieur a "zp_reward_max"') if data['zp_reward_min'].is_a?(Numeric) && data['zp_reward_max'].is_a?(Numeric) && data['zp_reward_min'] > data['zp_reward_max']
      check_stat_boost(data, where)
      check_pool(data['held_item_pool'], 'held_item_pool', where) { |name| item_exists?(name) ? nil : "objet inconnu \"#{name}\"" }
      check_pool(data['unreliable_moves'], 'unreliable_moves', where, :warning) { |name| move_exists?(name) ? nil : "capacite inconnue \"#{name}\" (sans effet)" }
      check_evolution_curve(data['evolution_curve'], where)
    end

    def check_stat_boost(data, where)
      tiers = data['stat_boost_tiers']
      percents = data['stat_boost_percents']
      excluded = data['stat_boost_excluded']
      unless tiers.is_a?(Array) && tiers.all?(Numeric)
        add(:error, where, '"stat_boost_tiers" doit etre une liste de nombres, ex. [50, 60, 80, 100]')
        tiers = nil
      end
      unless percents.is_a?(Array) && percents.all?(Numeric)
        add(:error, where, '"stat_boost_percents" doit etre une liste de nombres, ex. [5, 10, 15, 20]')
        percents = nil
      end
      if tiers && percents
        add(:error, where, "\"stat_boost_tiers\" (#{tiers.size} valeurs) et \"stat_boost_percents\" (#{percents.size} valeurs) n'ont pas la meme longueur") if tiers.size != percents.size
        add(:warning, where, '"stat_boost_tiers" devrait etre en ordre croissant') if tiers != tiers.sort
        percents.each { |percent| add(:error, where, "pourcentage de bonus hors limites (#{percent}) : 0 a 100 attendu") unless percent.between?(0, 100) }
      end
      return unless excluded.is_a?(Array)

      excluded.each { |stat| add(:error, where, "\"stat_boost_excluded\" : stat inconnue \"#{stat}\" (valeurs possibles : #{STAT_NAMES.join(' ')})") unless STAT_NAMES.include?(stat.to_s) }
    end

    def check_pool(list, name, where, severity = :error)
      return if list.nil?
      return add(:error, where, "\"#{name}\" doit etre une liste") unless list.is_a?(Array)

      list.each do |entry|
        problem = yield(entry)
        add(severity, where, "\"#{name}\" : #{problem}") if problem
      end
    end

    def check_evolution_curve(curve, where)
      return if curve.nil?

      valid = curve.is_a?(Array) && curve.size == 3 && curve.all? { |point| point.is_a?(Array) && point.size == 3 && point.all? { |w| w.is_a?(Numeric) && w >= 0 } }
      add(:error, where, '"evolution_curve" doit etre 3 listes de 3 nombres positifs, ex. [[1,0,0],[0,1,0],[0,0,1]]') unless valid
    end

    def check_trainers
      path = Zenith::Content::TRAINERS_FILE
      data = read_json(path)
      return unless data

      list = data.is_a?(Hash) ? data['trainers'] : data
      return add(:error, path, 'aucun dresseur (liste "trainers" absente ou vide)') unless list.is_a?(Array) && !list.empty?

      names = Hash.new(0)
      list.each_with_index do |trainer, index|
        name = trainer['name'].to_s
        where = "#{File.basename(path)} (dresseur ##{index + 1} #{name})"
        %w[name tag battler charset].each { |field| add(:error, where, "champ \"#{field}\" manquant") if trainer[field].to_s.empty? }
        names[name] += 1
        battler = File.join('graphics', 'battlers', "#{trainer['battler']}_big.png")
        charset = File.join('graphics', 'characters', "#{trainer['charset']}.png")
        add(:error, where, "sprite de combat introuvable : #{battler}") unless File.exist?(battler)
        add(:error, where, "sprite de carte introuvable : #{charset}") unless File.exist?(charset)
        %w[intro defeat victory].each do |pool|
          add(:error, where, "le tag \"#{trainer['tag']}\" n'a pas de dialogue \"#{pool}\" dans zenith_dialogues.json") if Zenith::Content.dialogue_pool(trainer['tag'], pool).empty?
        end
      end
      names.each { |name, count| add(:warning, File.basename(path), "le dresseur \"#{name}\" est present #{count} fois") if count > 1 && !name.empty? }
    end

    def check_dialogues
      path = Zenith::Content::DIALOGUES_FILE
      data = read_json(path)
      return unless data.is_a?(Hash)

      where = File.basename(path)
      texts = data['ui_texts'].is_a?(Hash) ? data['ui_texts'] : {}
      REQUIRED_TEXTS.each { |key| add(:error, where, "texte \"ui_texts.#{key}\" manquant") unless texts[key].is_a?(String) }
      REQUIRED_POOLS.each do |key|
        add(:error, where, "la liste \"#{key}\" est absente ou vide") unless data[key].is_a?(Array) && !data[key].empty?
      end
      add(:warning, where, '"announce_lines" : aucune ligne ne contient [Nom] (le nom du dresseur ne sera jamais dit)') if data['announce_lines'].is_a?(Array) && data['announce_lines'].none? { |line| line.include?('[Nom]') }
      %w[format_presentation_lines format_rules_lines].each do |key|
        Zenith::Format::ORDER.each do |format|
          pool = (data[key] || {})[format.to_s]
          add(:error, where, "\"#{key}.#{format}\" est absente ou vide") unless pool.is_a?(Array) && !pool.empty?
        end
      end
      %w[organizer_first_meeting organizer_start_lines organizer_follow_lines].each do |key|
        add(:error, where, "\"#{key}\" doit etre une liste de {\"who\": ..., \"text\": ...}") unless data[key].is_a?(Array) && data[key].all? { |entry| entry.is_a?(Hash) && entry['text'].is_a?(String) }
      end
      (data['tags'] || {}).each do |tag, pools|
        %w[intro defeat victory].each { |pool| add(:warning, where, "le tag \"#{tag}\" a une liste \"#{pool}\" vide") unless pools.is_a?(Hash) && pools[pool].is_a?(Array) && !pools[pool].empty? }
      end
    end

    def check_shop
      path = Zenith::Content::SHOP_FILE
      data = read_json(path)
      return unless data.is_a?(Hash)

      where = File.basename(path)
      list = data['battle_items']
      return add(:error, where, '"battle_items" doit etre une liste') unless list.is_a?(Array)

      seen = Hash.new(0)
      list.each do |entry|
        name = entry['item'].to_s
        add(:error, where, "objet inconnu \"#{name}\" (nom du fichier dans Data/Studio/items/, sans .json)") unless item_exists?(name)
        add(:error, where, "prix invalide pour \"#{name}\" (#{entry['price'].inspect}) : un entier superieur a 0 est attendu") unless entry['price'].is_a?(Integer) && entry['price'] > 0
        add(:warning, where, "\"#{name}\" n'a pas de description") if entry['description'].to_s.strip.empty?
        seen[name] += 1
      end
      seen.each { |name, count| add(:warning, where, "\"#{name}\" est vendu #{count} fois") if count > 1 }
    end

    def check_blacklist
      path = Zenith::Content::BLACKLIST_FILE
      data = read_json(path)
      return unless data.is_a?(Hash)

      where = File.basename(path)
      Array(data['pokemon']).each { |name| add(:warning, where, "Pokemon inconnu \"#{name}\" (inutile dans la blacklist)") unless creature_exists?(name) }
      Array(data['moves']).each { |name| add(:warning, where, "capacite inconnue \"#{name}\" (inutile dans la blacklist)") unless move_exists?(name) }
    end

    # ---- database lookups (the game's Studio data) -----------------------------------------------

    def item_exists?(name)
      return data_item(name.to_sym).db_symbol != :__undef__
    rescue StandardError
      return false
    end

    def move_exists?(name)
      return data_move(name.to_sym).db_symbol != :__undef__
    rescue StandardError
      return false
    end

    def creature_exists?(name)
      return data_creature(name.to_sym).db_symbol != :__undef__
    rescue StandardError
      return false
    end
  end

  # Runs the report once, on the first frame of the first map of a debug launch, and tells the
  # developer if something is wrong.
  module ValidatorHook
    def update
      unless Zenith::Validator.instance_variable_get(:@reported)
        problems = Zenith::Validator.report_once
        display_message(Zenith::Validator.summary(problems)) unless problems.empty?
      end
      super
    end
  end
end

Scene_Map.prepend(Zenith::ValidatorHook)
