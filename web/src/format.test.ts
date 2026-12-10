import { describe, expect, it } from 'vitest'
import { query } from './api'
import { money, percent } from './format'

describe('ledger presentation', () => {
  it('formats exact minor units beyond the JavaScript safe integer limit', () => {
    expect(money('900719925474099312345')).toBe('$9,007,199,254,740,993,123.45')
    expect(money('-1')).toBe('−$0.01')
    expect(money('0')).toBe('$0.00')
  })

  it('distinguishes undefined rates from zero', () => {
    expect(percent(null)).toBe('—')
    expect(percent(0)).toBe('0.0%')
    expect(percent(.125)).toBe('12.5%')
  })

  it('encodes cursor and search filters', () => {
    expect(query({ q: 'a & b', before: 34, account: '', limit: undefined })).toBe('?q=a+%26+b&before=34')
  })
})
