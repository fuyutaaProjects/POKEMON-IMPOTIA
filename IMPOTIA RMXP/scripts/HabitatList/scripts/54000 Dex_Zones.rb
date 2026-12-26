# HabitatList (original plugin by eavenJungko) - ported 2026-09-23 to the PSDK 26.60 Pokedex
# architecture (GamePlay::Dex now uses a Presenter + UI::Dex::DexListComposition + CreaturePage,
# the single-creature page lives in GamePlay::DexInfo). The original replaced whole methods of
# GamePlay::Dex with the old API (crash: "generate_selected_pokemon_array wrong number of
# arguments"). This version only EXTENDS the engine's Dex through a prepended module and adds two
# states on top of the engine's LIST(0) / INFO(1) / WORLDMAP(2):
#   3 = habitat (zone) list, 4 = habitat detail (the creatures of the selected wild group).
# Y on the creature list opens the habitat list (it used to toggle "seen only", as in the
# original plugin), Y on the habitat list goes back.
module GamePlay
  class Dex
    # Maximum number of creature sprites shown for one wild group
    MAX_ENCOUNTERS = 12
    # Number of habitat buttons shown at once (same window as the creature list)
    ZONE_BUTTON_COUNT = 6
    # Interface state: habitat (zone / wild group) list
    STATE_ZONE_LIST = 3
    # Interface state: creatures of the selected habitat
    STATE_ZONE_INFO = 4

    # Habitat extension of the engine's Pokedex scene
    module HabitatExtension
      # Create the Pokedex scene and the list of habitats
      def initialize(pokedex = $pokedex)
        super
        @zone_index = 0
        generate_group_list
      end

      # Update the UI inputs
      # @return [Boolean] false when an input was consumed
      def update_navigation
        return update_zone_list_navigation if @state == STATE_ZONE_LIST
        return update_zone_info_navigation if @state == STATE_ZONE_INFO
        return super
      end

      private

      # @return [Boolean] whether the state is one of the habitat states
      def zone_state?(state)
        return state == STATE_ZONE_LIST || state == STATE_ZONE_INFO
      end

      # Button texts of the help bar: the engine's 3 states + habitat list + habitat detail
      def button_texts
        texts = super
        texts[0] = [ext_text(9000, 6), nil, ext_text(9000, 170), ext_text(9000, 9)]
        texts << [ext_text(9000, 6), nil, ext_text(9000, 171), ext_text(9000, 9)]
        texts << [nil, nil, nil, ext_text(9000, 9)]
        return texts
      end

      # Create the habitat UI right after the engine's own graphics (Graphics.sort_z and the first
      # change_state run after this in Dex#create_graphics)
      def create_worldmap
        super
        create_zone_ui
      end

      def create_zone_ui
        @zone_buttons = Array.new(ZONE_BUTTON_COUNT) { |i| UI::DexButtonZone.new(@viewport, i) }
        @zone_face = UI::DexWinZone.new(@viewport)
        @zone_battlers = Array.new(MAX_ENCOUNTERS) { |i| UI::ZoneBattlers.new(@viewport, i) }
        @zone_descr = UI::SpriteStack.new(@viewport, default_cache: :pokedex)
        @zone_descr_text = @zone_descr.add_text(11, 151, 298, 16, nil.to_s, color: 10)
        hide_zone_ui
      end

      def hide_zone_ui
        return unless @zone_buttons

        @zone_buttons.each { |button| button.visible = false }
        @zone_face.visible = false
        @zone_battlers.each { |battler| battler.visible = false }
        @zone_descr.visible = false
      end

      def change_state(state)
        return change_zone_state(state) if zone_state?(state)

        hide_zone_ui
        super
      end

      def change_zone_state(state)
        @state = state
        @base_ui.mode = state
        @composition.change_state(state)
        @composition.buttons.each { |button| button.visible = false }
        frame = state == STATE_ZONE_INFO ? UI::Dex::DexListComposition::FRAME_INFO_BITMAP : UI::Dex::DexListComposition::FRAME_BITMAP
        @composition.frame.set_bitmap(frame, :pokedex)
        @creature_page.face_visible = false
        @creature_page.details_visible = false
        @pokemon_worldmap.visible = false
        hide_zone_ui
        if state == STATE_ZONE_LIST
          show_zone_list
        else
          show_zone_info
        end
      end

      def show_zone_list
        @composition.seen_got.visible = true
        update_zone_list
      end

      def update_zone_list
        size = @allgroups.size
        scrollbar = @composition.scrollbar
        scrollbar.visible = size > 1
        if size > 1
          scrollbar.max_index = size - 1
          scrollbar.index = @zone_index
        end
        base_index = @composition.calc_base_index(size, @zone_index)
        @zone_buttons.each_with_index do |button, slot|
          position = base_index + slot
          entry = position >= 0 ? @allgroups[position] : nil
          button.visible = !entry.nil?
          next unless entry

          button.data = entry
          button.selected = (position == @zone_index)
          @composition.arrow.y = button.y + 11 if position == @zone_index
        end
        @composition.arrow.visible = !@allgroups.empty?
        seen, caught = zone_counts(@allgroups[@zone_index]&.first)
        @composition.update_seen_got(seen, caught)
      end

      # @param group [Studio::Group, nil]
      # @return [Array<Integer>] number of creatures seen and caught in the group
      def zone_counts(group)
        return [0, 0] unless group

        seen = group.encounters.count { |enc| $pokedex.creature_seen?(enc.specie, enc.form) }
        caught = group.encounters.count { |enc| $pokedex.creature_caught?(enc.specie, enc.form) }
        return [seen, caught]
      end

      def show_zone_info
        entry = @allgroups[@zone_index]
        return unless entry

        group, zone = entry
        @zone_face.visible = true
        @zone_face.data = entry
        show_zone_battlers(group)
        @zone_descr.visible = true
        @zone_descr_text.multiline_text = ext_text(100064, zone.id)
      end

      # @param group [Studio::Group]
      def show_zone_battlers(group)
        encounters = group.encounters.first(MAX_ENCOUNTERS)
        half = (encounters.size / 2.0).ceil
        encounters.each_with_index do |enc, i|
          battler = @zone_battlers[i]
          battler.data = PFM::Pokemon.generate_from_hash(id: enc.specie, level: 1, no_shiny: true, form: enc.form)
          if encounters.size > 6
            battler.set_position(40 * (i % half), i > (half - 1) ? 48 : 0)
          else
            battler.set_position(32 * i, 24)
          end
        end
      end

      def update_zone_list_navigation
        return true if @allgroups.empty?

        max_index = @allgroups.size - 1
        return true unless index_changed(:@zone_index, :UP, :DOWN, max_index) || jump_zone_page(max_index)

        update_zone_list
        return false
      end

      def update_zone_info_navigation
        return true if @allgroups.empty?
        return true unless index_changed(:@zone_index, :UP, :DOWN, @allgroups.size - 1)

        change_zone_state(STATE_ZONE_INFO)
        return false
      end

      def jump_zone_page(max_index)
        previous_index = @zone_index
        @zone_index = (@zone_index - PAGE_JUMP).clamp(0, max_index) if Input.repeat?(:LEFT)
        @zone_index = (@zone_index + PAGE_JUMP).clamp(0, max_index) if Input.repeat?(:RIGHT)
        return @zone_index != previous_index
      end

      def update_mouse_wheel
        return super unless @state == STATE_ZONE_LIST
        return false if Mouse.wheel == 0 || @allgroups.empty?

        @zone_index = (@zone_index - Mouse.wheel) % @allgroups.size
        Mouse.wheel = 0
        update_zone_list
        return true
      end

      def action_a
        case @state
        when STATE_ZONE_LIST
          return play_buzzer_se if @allgroups.empty?

          play_decision_se
          change_state(STATE_ZONE_INFO)
        when STATE_ZONE_INFO
          play_buzzer_se
        else
          super
        end
      end

      def action_b
        case @state
        when STATE_ZONE_LIST
          play_cancel_se
          @running = false
        when STATE_ZONE_INFO
          play_cancel_se
          change_state(STATE_ZONE_LIST)
        else
          super
        end
      end

      def action_x
        return if zone_state?(@state)

        super
      end

      def action_y
        case @state
        when STATE_LIST
          change_state(STATE_ZONE_LIST)
        when STATE_ZONE_LIST
          change_state(STATE_LIST)
        when STATE_ZONE_INFO
          nil
        else
          super
        end
      end

      # Build the list of [group, zone] pairs of the visited zones
      # @return [Array<Array(Studio::Group, Studio::Zone)>]
      def generate_group_list
        zones = each_data_zone.select { |zone| $env.visited_zone?(zone) }
        unordered = []
        each_data_group.each do |group|
          condition = group.custom_conditions[0]
          # skips the morning and evening groups to only keep day and night
          next if condition && condition.type == :enabled_switch && (condition.value == 13 || condition.value == 14)

          zones.each do |zone|
            unordered << [group, zone] if zone.wild_groups.include?(group.db_symbol)
          end
        end
        @allgroups = zones.flat_map { |zone| unordered.select { |entry| entry[1] == zone } }
        @zone_index = current_zone_index
      end

      # @return [Integer] index in @allgroups of the zone the player is currently in (0 if none)
      def current_zone_index
        current = $env.get_current_zone_data&.db_symbol
        return @allgroups.index { |entry| entry[1].db_symbol == current } || 0
      end
    end

    prepend HabitatExtension
  end
end

module UI
  # Safe bitmap helpers shared by the habitat panels (missing pokedex images must never crash the scene)
  module HabitatBitmap
    private

    # Show an image of graphics/pokedex in a sprite, hiding the sprite if the image does not exist
    # @param sprite [Sprite]
    # @param name [String, nil]
    def show_pokedex_image(sprite, name)
      name = name.to_s
      exist = !name.empty? && RPG::Cache.pokedex_exist?(name)
      sprite.set_bitmap(name, :pokedex) if exist
      sprite.visible = exist
    end

    # @param group [Studio::Group]
    # @return [Boolean]
    def all_caught?(group)
      return group.encounters.all? { |mon| $pokedex.creature_caught?(mon.specie, mon.form) }
    end
  end

  # Button of the habitat list
  class DexButtonZone < SpriteStack
    include HabitatBitmap

    # @param viewport [Viewport]
    # @param index [Integer] index of the sprite in the viewport
    def initialize(viewport, index)
      super(viewport, 147, 62, default_cache: :pokedex)
      create_sprites
      fix_position(index)
    end

    # @param arr [Array(Studio::Group, Studio::Zone)]
    def data=(arr)
      super(arr)
      @group = arr[0]
      @zone = arr[1]
      update_text
    end

    # Tell the button if it's selected or not : change the obfuscator visibility & x position
    # @param value [Boolean] the selected state
    def selected=(value)
      @obfuscator.visible = !value
      set_position(value ? 147 : 163, y)
    end

    private

    def create_sprites
      add_background('But_List')
      @catch_icon = add_sprite(119, 9, 'Catch')
      @systag_icon = add_sprite(1, 1, 'Grass')
      @name = add_text(35, 16, 116, 16, '', color: 10)
      @obfuscator = add_foreground('But_ListShadow')
    end

    def update_text
      @name.text = @zone.name
      show_pokedex_image(@systag_icon, @group.tool.nil? ? @group.system_tag : @group.tool)
      @catch_icon.visible = all_caught?(@group)
    end

    # Adjust the position according to the index
    # @param index [Integer] index of the sprite in the viewport
    def fix_position(index)
      set_position(index == 0 ? 147 : 163, y - 40 + index * 40)
    end
  end

  # Panel showing the habitat (zone + wild group) information
  class DexWinZone < SpriteStack
    include HabitatBitmap

    # @param viewport [Viewport]
    def initialize(viewport)
      super(viewport, 3, 9, default_cache: :pokedex)
      create_sprites
    end

    # @param arr [Array(Studio::Group, Studio::Zone)]
    def data=(arr)
      super(arr)
      @group = arr[0]
      @zone = arr[1]
      update_text
    end

    private

    def create_sprites
      add_background('WinZone')
      @catch_icon = add_sprite(285, 32, 'Catch')
      @systag_icon = add_sprite(277, 53, 'Grass')
      @vstype_icon = add_sprite(277, 89, 'simple')
      @time_icon = add_sprite(277, 108, NO_INITIAL_IMAGE)
      @name = add_text(3, 6, 116, 19, '', 1, color: 10)
      @name.bold = true
    end

    def update_text
      @name.text = @zone.name.upcase
      show_pokedex_image(@systag_icon, @group.tool.nil? ? @group.system_tag : @group.tool)
      show_pokedex_image(@vstype_icon, @group.vs_type)
      time_image = nil
      if (c = @group.custom_conditions[0]) && c.type == :enabled_switch
        time_image = 'daytime' if c.value == 11
        time_image = 'nighttime' if c.value == 12
      end
      show_pokedex_image(@time_icon, time_image)
      @catch_icon.visible = all_caught?(@group)
    end
  end

  # Sprite of one creature of a habitat
  class ZoneBattlers < SpriteStack
    # @param viewport [Viewport]
    # @param index [Integer] index of the sprite
    def initialize(viewport, index)
      super(viewport, 3, 9, default_cache: :pokedex)
      @index = index || 0
      create_sprites
    end

    # Update the graphics
    def update_graphics
      @sprite.update
    end

    # @param pokemon [PFM::Pokemon]
    def data=(pokemon)
      super
      update_info_visibility(pokemon)
    end

    private

    def create_sprites
      @sprite = add_sprite(50, 100, NO_INITIAL_IMAGE, type: PokemonFaceSprite)
    end

    # Define if the Pokemon is displayed by the UI
    # @param creature [PFM::Pokemon]
    def update_info_visibility(creature)
      is_seen = creature && ($pokedex.creature_seen?(creature.id, creature.form) || $pokedex.creature_caught?(creature.id, creature.form))
      @sprite.set_bitmap('000', :pokedex) unless is_seen
      @sprite.visible = true
    end
  end
end
