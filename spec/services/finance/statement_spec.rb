# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Finance::Statement do
  let(:text) { Rails.root.join('spec/fixtures/finance/statement.txt').read }

  it 'breaks the statement into dated lines with amount, balance and who' do
    lines = described_class.new.parse(text)

    expect(lines.size).to eq(6)
    expect(lines.first.to_h).to eq(
      date: Date.new(2026, 9, 30), doc: '100001', history: 'PIX RECEBIDO', cents: 20_000,
      balance_cents: 120_000, who: 'ANA TESOUREIRA'
    )
    expect(lines.map(&:cents)).to eq([20_000, 15_000, 5_000, -107_449, 120, -30_000])
  end

  it 'keeps a line without REM/DES, carrying the date of the day' do
    line = described_class.new.parse(text)[4]

    expect([line.date, line.history, line.who]).to eq([Date.new(2026, 10, 31), 'RENDIMENTO', nil])
  end

  it "reads the account holder's name" do
    expect(described_class.new.holder(text)).to eq('ANA TESOUREIRA DA SILVA')
  end

  it 'drops repeated lines when statements overlap' do
    expect(described_class.new.parse(text + text).size).to eq(6)
  end

  it 'reads a history on the same row as the date and amounts (Invest Fácil)' do
    text = <<~TEXT
      23/06/2026   2573-APLIC.INVEST FACIL                           4973813                                     R$ -2.084,46          R$ 1,00
                   3584-RENTAB.INVEST FACILCRED*                        4973814               R$ 0,03                                    R$ 1,03
    TEXT

    lines = described_class.new.parse(text)

    expect(lines.map { [_1.date, _1.history, _1.cents, _1.balance_cents] }).to eq(
      [[Date.new(2026, 6, 23), 'APLIC.INVEST FACIL', -208_446, 100],
       [Date.new(2026, 6, 23), 'RENTAB.INVEST FACILCRED*', 3, 103]]
    )
  end

  it 'keeps Invest Fácil moves that share a Docto. number, and a repeated one once' do
    text = <<~TEXT
      01/07/2026   2571-RESGATE INVEST FACIL                         7000001               R$ 1.000,00                                R$ 1.010,00
                   3584-RENTAB.INVEST FACILCRED*                        7000001               R$ 0,05                                    R$ 1.010,05
      07/07/2026   2571-RESGATE INVEST FACIL                         7000001               R$ 200,00                                  R$ 1.210,05
                   Últimos lançamentos
      01/07/2026   2571-RESGATE INVEST FACIL                         7000001               R$ 1.000,00                                R$ 1.000,50
    TEXT

    expect(described_class.new.parse(text).map(&:cents)).to eq([100_000, 5, 20_000])
  end

  it 'reads a bill payment whose Docto. is short and whose history comes after the amounts' do
    text = <<~TEXT
      10/07/2025                                                            3                                            R$ -45,00             R$ 1.500,00
                   PAGTO COBRANCA VIA NEXT

                   984-CONTA DE AGUA E ESGOTO
                                                                       7000002                                     R$ -30,00            R$ 1.470,00
                   EMPRESA DE AGUA
    TEXT

    expect(described_class.new.parse(text).map { [_1.doc, _1.history, _1.cents] }).to eq(
      [['3', 'PAGTO COBRANCA VIA NEXT', -4_500], ['7000002', 'CONTA DE AGUA E ESGOTO', -3_000]]
    )
  end
end
