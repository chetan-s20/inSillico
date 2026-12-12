"use client";

import { createContext, useContext, useEffect, useState, ReactNode } from "react";
import { createClient } from "@/lib/supabase/client";
import type { User, Session } from "@supabase/supabase-js";

interface Profile {
    id: string;
    full_name: string | null;
    role: string;
    credits: number;
    avatar_url: string | null;
}

interface AuthContextType {
    user: User | null;
    session: Session | null;
    profile: Profile | null;
    loading: boolean;
    signIn: (email: string, password: string) => Promise<{ error: string | null }>;
    signUp: (email: string, password: string, fullName: string) => Promise<{ error: string | null }>;
    signOut: () => Promise<void>;
    refreshProfile: () => Promise<void>;
}

const AuthContext = createContext<AuthContextType | undefined>(undefined);

export function AuthProvider({ children }: { children: ReactNode }) {
    const [user, setUser] = useState<User | null>(null);
    const [session, setSession] = useState<Session | null>(null);
    const [profile, setProfile] = useState<Profile | null>(null);
    const [loading, setLoading] = useState(true);
    const supabase = createClient();

    const fetchProfile = async (userId: string) => {
        const { data } = await supabase
            .from("profiles")
            .select("*")
            .eq("id", userId)
            .single();
        return data as Profile | null;
    };

    const refreshProfile = async () => {
        if (user) setProfile(await fetchProfile(user.id));
    };

    useEffect(() => {
        let profileRequest = 0;
        let profileTimer: ReturnType<typeof setTimeout> | undefined;

        const { data: { subscription } } = supabase.auth.onAuthStateChange(
            (_event, newSession) => {
                const request = ++profileRequest;
                clearTimeout(profileTimer);
                setSession(newSession);
                setUser(newSession?.user ?? null);
                if (!newSession) {
                    setProfile(null);
                    setLoading(false);
                    return;
                }

                // Supabase holds its auth lock while dispatching this callback.
                profileTimer = setTimeout(async () => {
                    try {
                        const currentProfile = await fetchProfile(newSession.user.id);
                        if (request === profileRequest) setProfile(currentProfile);
                    } finally {
                        if (request === profileRequest) setLoading(false);
                    }
                }, 0);
            }
        );

        return () => {
            ++profileRequest;
            clearTimeout(profileTimer);
            subscription.unsubscribe();
        };
        // eslint-disable-next-line react-hooks/exhaustive-deps
    }, []);

    const signIn = async (email: string, password: string) => {
        const { error } = await supabase.auth.signInWithPassword({ email, password });
        return { error: error?.message ?? null };
    };

    const signUp = async (email: string, password: string, fullName: string) => {
        const { error } = await supabase.auth.signUp({
            email,
            password,
            options: { data: { full_name: fullName } },
        });
        return { error: error?.message ?? null };
    };

    const signOut = async () => {
        await supabase.auth.signOut();
        setUser(null);
        setSession(null);
        setProfile(null);
    };

    return (
        <AuthContext.Provider
            value={{
                user, session, profile: profile?.id === user?.id ? profile : null,
                loading, signIn, signUp, signOut, refreshProfile,
            }}
        >
            {children}
        </AuthContext.Provider>
    );
}

export function useAuth() {
    const context = useContext(AuthContext);
    if (!context) throw new Error("useAuth must be used within AuthProvider");
    return context;
}
