import { NextResponse } from 'next/server';
import { getStats } from '@/bot/database';

export function GET() {
  try {
    const stats = getStats();
    return NextResponse.json(stats);
  } catch (error) {
    console.error('Stats API error:', error);
    return NextResponse.json(
      { total: 0, approved: 0, pending: 0, users: 0 },
    );
  }
}
