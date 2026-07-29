import { NextResponse } from 'next/server';
import { getCategories } from '@/bot/database';

export function GET() {
  try {
    const categories = getCategories();
    return NextResponse.json(categories);
  } catch (error) {
    console.error('Categories API error:', error);
    return NextResponse.json([]);
  }
}
