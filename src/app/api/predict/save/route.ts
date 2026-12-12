/**
 * Next.js API Route — Save ML Prediction Results to Supabase
 * 
 * POST /api/predict/save
 * Body: {
 *   smiles: string,
 *   molecule_name?: string,
 *   formula?: string,
 *   molecular_weight?: number,
 *   properties: { logp, pka, solubility, tpsa, bioavailability, toxicity },
 *   toxicity_screening?: { herg_inhibition, ames_mutagenicity, hepatotoxicity },
 *   confidence?: number,
 *   runtime_ms?: number,
 *   model_type?: string,
 * }
 */

import { NextRequest, NextResponse } from "next/server";
import { createClient } from "@/lib/supabase/server";

export async function POST(req: NextRequest) {
    try {
        const supabase = await createClient();
        const { data: { user } } = await supabase.auth.getUser();
        if (!user) {
            return NextResponse.json({ error: "Sign in to save a prediction" }, { status: 401 });
        }

        const body = await req.json().catch(() => null);
        if (!body || typeof body !== "object") {
            return NextResponse.json({ error: "Invalid JSON body" }, { status: 400 });
        }
        const {
            smiles,
            molecule_name,
            formula,
            molecular_weight,
            properties,
            toxicity_screening,
            confidence,
            runtime_ms,
            model_type,
        } = body;

        if (typeof smiles !== "string" || !smiles.trim() ||
            !properties || typeof properties !== "object" || Array.isArray(properties)) {
            return NextResponse.json(
                { error: "Missing required fields: 'smiles' and 'properties'" },
                { status: 400 }
            );
        }

        const record = {
            user_id: user.id,
            smiles: smiles.trim(),
            molecule_name: molecule_name || formula || "Unknown",
            formula: formula || null,
            molecular_weight: molecular_weight ?? null,
            properties: properties, // full properties object from ML server
            toxicity_screening: toxicity_screening || null,
            confidence: confidence ?? null,
            runtime_ms: runtime_ms ?? null,
            model_type: model_type ?? null,
            status: "completed",
        };

        const { data, error } = await supabase
            .from("prediction_results")
            .insert(record)
            .select("id")
            .single();

        if (error) {
            console.error("Supabase insert error:", error);
            return NextResponse.json(
                { error: "Failed to save prediction result" },
                { status: 500 }
            );
        }

        return NextResponse.json({
            success: true,
            id: data.id,
            message: "Prediction result saved successfully",
        });

    } catch (error) {
        console.error("Save prediction error:", error);
        return NextResponse.json(
            { error: "Failed to save prediction result" },
            { status: 500 }
        );
    }
}
