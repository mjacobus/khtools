# frozen_string_literal: true

module Finance
  # The lines of a bank statement (next/Bradesco, `pdftotext -layout`). Each entry is a
  # "3212-PIX RECEBIDO" history row, an amounts row (date only on the day's first entry) and,
  # for Pix, a "REM:"/"DES:" row with who sent or got it. A bill paid in the app ("PAGTO
  # COBRANCA VIA NEXT") has a short Docto. and its history on the row after the amounts.
  # Overlapping statements, and the "Últimos lançamentos" at the end, repeat lines: kept once.
  # Invest Fácil moves all share one Docto., so the Docto. alone doesn't tell lines apart.
  class Statement
    Line = Struct.new(:date, :doc, :history, :cents, :balance_cents, :who, keyword_init: true) do
      # ponytail: two equal moves on the same day with the same Docto. count once; add the
      # statement's own order to the key if that ever happens.
      def key = [date, doc, history, cents]
    end

    DATE = %r{\A\s*(\d\d/\d\d/\d{4})}
    # Alone on its row, or on the amounts row (with the date, on Invest Fácil moves).
    HISTORY = %r{\A(?:\d\d/\d\d/\d{4})?\s+\d{3,4}-(.+?)(?:\s{2,}|\s*\z)}
    AMOUNTS = /\s(\d+)\s+(R\$ -?[\d.,]+)\s+(?:R\$ -?[\d.,]+\s+)?R\$ (-?[\d.,]+)\s*\z/
    WHO = %r{\A\s+(?:REM|DES|DEST): (.+?)(?:\s+\d\d/\d\d)?\s*\z}
    TEXT = /\A\s+([^\s$][^$]*?)\s*\z/
    HOLDER = /^\s*Nome:\s+(.+?)\s*$/

    def holder(text) = text[HOLDER, 1]

    def parse(text)
      @lines = []
      @untitled = false
      text.each_line { |row| read(row) }
      @lines.uniq(&:key)
    end

    private

    def read(row)
      if row[DATE, 1]
        @date = Date.strptime(row[DATE, 1], '%d/%m/%Y')
      end
      history = row[HISTORY, 1]
      if history
        @history = history
        @untitled = false
      end
      amounts(row) || who(row) || late_history(row)
    end

    def amounts(row)
      match = row.match(AMOUNTS)
      if match
        @lines << Line.new(date: @date, doc: match[1], history: @history, cents: cents(match[2]),
                           balance_cents: cents(match[3]))
        @history = nil
        @untitled = @lines.last.history.nil?
      end
      match
    end

    # Only the row right after amounts that came without a history.
    def late_history(row)
      text = row[TEXT, 1]
      if text && @untitled
        @lines.last.history = text
      end
      @untitled &&= text.nil?
    end

    def who(row)
      name = row[WHO, 1]
      if name && @lines.any?
        @lines.last.who = name
      end
    end

    def cents(text)
      (text.delete('R$. ').tr(',', '.').to_d * 100).to_i
    end
  end
end
