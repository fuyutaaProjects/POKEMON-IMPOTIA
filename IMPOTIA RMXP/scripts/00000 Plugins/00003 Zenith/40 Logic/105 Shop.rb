# Zenith plugin - the ZP shop. Opened by the "Boutique du Zenith" NPC (map108) with a single
# Call Script command: `Zenith::Shop.open`.
#
# 2026-09-23 (user request "voir le sprite des items sur la meme ligne"): the shop now uses PSDK's
# own shop scene (GamePlay::Shop, 4_Systems_203_Shop.rb - item icon, name and price on each line,
# description panel, scrollbar, mouse) instead of a text-only choice list. It is subclassed only
# to swap the currency: ZP (variable 479) instead of the player's money, our own descriptions
# (real values, editable in zenith_shop.json) instead of the engine's, and the "already in the bag
# so hidden" rule removed (unlimited-use items would otherwise vanish after one purchase).
module Zenith
  module Shop
    # Variable holding the ZP (zenith_zp)
    ZP_VARIABLE = 479

    module_function

    def open
      entries = Zenith::Content.shop_battle_items
      return if entries.empty?

      $scene.call_scene(Zenith::ShopScene, entries)
    end

    def current_zp
      $game_variables[ZP_VARIABLE]
    end
  end

  # PSDK's shop scene, paid in ZP
  class ShopScene < GamePlay::Shop
    # @param entries [Array<Hash>] Zenith::Content.shop_battle_items ({item:, price:, description:})
    def initialize(entries)
      @zenith_entries = entries
      super(entries.map { |entry| entry[:item] }, entries.to_h { |entry| [entry[:item], entry[:price]] })
    end

    private

    # Same as the engine's, without dropping unlimited-use items the player already owns
    def get_definitive_list_price
      items = []
      prices = []
      @list_item.each do |item|
        price = @price_overwrite[item]
        next unless price && price > 0

        items << item
        prices << price
      end
      @list_item = items
      @list_price = prices
    end

    def create_money_window
      super
      @gold_window.instance_variable_get(:@money_text).text = Zenith::Content.text(:zp_label)
    end

    def update_money_text
      @gold_window.text = Zenith::Shop.current_zp.to_s
    end

    # Our own description (exact in-game values) instead of the engine's generic one
    def update_item_desc
      super
      entry = @zenith_entries.find { |candidate| candidate[:item] == @list_item[@index] }
      update_item_desc_text(entry[:description]) if entry && !entry[:description].to_s.empty?
    end

    def action_a
      price = @list_price[@index]
      return display_message(Zenith::Content.text(:shop_not_enough)) if Zenith::Shop.current_zp < price

      buy_one
    end

    # Quantities offered in the purchase menu (only those the player can afford and carry)
    QUANTITIES = [1, 2, 3, 4, 5, 6].freeze

    # Asks how many, then confirms. Buying several at once lets the player equip a whole team in
    # one go (2026-09-23).
    def buy_one
      db_symbol = @list_item[@index]
      name = data_item(db_symbol).name
      price = @list_price[@index]
      quantity = ask_quantity(db_symbol, price)
      return unless quantity

      total = price * quantity
      confirm = Zenith::Content.text(:shop_confirm, Quantite: quantity, Objet: name, Total: total)
      return unless display_message(confirm, 1, Zenith::Content.text(:shop_buy), Zenith::Content.text(:cancel)) == 0

      $game_variables[Zenith::Shop::ZP_VARIABLE] -= total
      update_money_text
      $game_system.se_play(Configs.sounds.buy_se)
      $bag.add_item(db_symbol, quantity)
      @what_was_buyed << db_symbol unless @what_was_buyed.include?(db_symbol)
      display_message(Zenith::Content.text(:shop_done, Quantite: quantity, Objet: name, ZP: Zenith::Shop.current_zp))
    end

    # @return [Integer, nil] chosen quantity, nil if cancelled or the bag can't carry more
    def ask_quantity(db_symbol, price)
      max = Zenith::Shop.current_zp / price
      bag_limit = Configs.settings.max_bag_item_count
      max = [max, bag_limit - $bag.item_quantity(db_symbol)].min if bag_limit > 0
      if max <= 0
        display_message(Zenith::Content.text(:shop_bag_full))
        return nil
      end
      options = QUANTITIES.select { |quantity| quantity <= max }
      return options.first if options.size == 1

      choice = display_message(Zenith::Content.text(:shop_quantity_prompt), 1, *options.map(&:to_s), Zenith::Content.text(:cancel))
      return nil if choice.nil? || choice >= options.size

      return options[choice]
    end
  end
end
