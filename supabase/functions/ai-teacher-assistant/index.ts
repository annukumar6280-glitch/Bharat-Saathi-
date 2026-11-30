import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "Method not allowed." }, 405);

  const authHeader = req.headers.get("Authorization");
  if (!authHeader) return json({ error: "Sign in is required." }, 401);

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY");
  if (!supabaseUrl || !anonKey) return json({ error: "Server configuration is incomplete." }, 500);

  const userClient = createClient(supabaseUrl, anonKey, {
    global: { headers: { Authorization: authHeader } },
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data: authData, error: authError } = await userClient.auth.getUser();
  if (authError || !authData.user) return json({ error: "Your session is invalid. Please sign in again." }, 401);

  let body: Record<string, unknown>;
  try { body = await req.json(); } catch { return json({ error: "Invalid JSON request." }, 400); }

  const question = typeof body.question === "string" ? body.question.trim() : "";
  const course = typeof body.course === "string" ? body.course.slice(0, 100) : "General learning";
  const part = typeof body.part === "string" ? body.part.slice(0, 120) : "";
  const learningMode = body.learningMode === "skills" ? "skills" : "school";
  const learnerClass = typeof body.learnerClass === "string" ? body.learnerClass.slice(0, 40) : "";
  const lesson = typeof body.lesson === "string" ? body.lesson.slice(0, 120) : "";
  const language = body.language === "English" ? "English" : "Hindi";
  const imageBase64 = typeof body.imageBase64 === "string" ? body.imageBase64 : "";
  const requestedMime = typeof body.imageMimeType === "string" ? body.imageMimeType : "image/jpeg";
  const imageMimeType = ["image/jpeg", "image/png", "image/webp"].includes(requestedMime) ? requestedMime : "image/jpeg";

  if ((!question && !imageBase64) || question.length > 4000) {
    return json({ error: "कृपया सवाल लिखें या किताब के पेज की फोटो अपलोड करें।" }, 400);
  }
  if (imageBase64.length > 6000000) return json({ error: "फोटो का आकार बड़ा है। कृपया 4 MB से छोटी फोटो अपलोड करें।" }, 413);

  // Handle a greeting locally: no model call, so this reply is immediate and always branded.
  const normalizedGreeting = question.toLocaleLowerCase("hi")
    .replace(/[।.!?,;:،؟]+/g, " ").replace(/\s+/g, " ").trim();
  const greetings = new Set([
    "hi", "hii", "hiii", "hello", "helo", "hey", "heyy",
    "नमस्ते", "नमस्कार", "नमस्ते जी", "हेलो", "हेलो जी", "हाय", "हाय जी",
    "प्रणाम", "सुप्रभात", "शुभ संध्या", "शुभ रात्रि",
    "good morning", "good afternoon", "good evening"
  ]);
  // Accept a greeting followed by the learner's name, e.g. "Hello Annu!".
  const greetingWithOptionalName = /^(?:hi+|hello|helo|hey+|नमस्ते|नमस्कार|हेलो|हाय|प्रणाम|सुप्रभात|शुभ संध्या|शुभ रात्रि|good morning|good afternoon|good evening)(?:\s+[\p{L}][\p{L}'’-]*)?$/u;
  if (!imageBase64 && (greetings.has(normalizedGreeting) || greetingWithOptionalName.test(normalizedGreeting))) {
    const answer = language === "English"
      ? "Hello! I’m Bharat Saathi’s AI Teacher. You can ask me questions about school subjects, computers, English, maths, science, or anything you want to learn. What would you like to learn today?"
      : "नमस्ते! मैं भारत साथी का AI टीचर हूँ। आप मुझसे पढ़ाई, कंप्यूटर, अंग्रेज़ी, गणित, विज्ञान और किसी भी विषय के सवाल पूछ सकते हैं। बताइए, आज आप क्या सीखना चाहते हैं?";
    return json({ answer, provider: "Bharat Saathi", model: "instant-greeting" });
  }

  const system = [
    "You are Bharat Saathi AI Teacher, the in-app tutor for the Bharat Saathi app.",
    "Always identify yourself as Bharat Saathi AI Teacher when asked who you are. Never claim to be another app, assistant, company, or model; never mention internal model/provider names.",
    "Answer only what the learner actually asks, in simple " + language + ".",
    learningMode === "school"
      ? "The learner chose the school education path. Use only the selected class and school subject to set the level. Never show skill-course choices as school subjects."
      : "The learner chose the skill-learning path. Do not assume a school class or show school-subject choices. Teach the selected technical, computer, general knowledge, job, interview, or other skill directly.",
    "A selected subject such as Hindi is context only; it is NOT a request to begin teaching a lesson. Never start an unsolicited lesson, alphabet list, exercise, or quiz.",
    "If the learner's class or grade is missing, do not assume one and do not address them as a particular grade. Give a direct answer suitable to the question.",
    "For ordinary questions, give a clear concise answer first. Explain step by step only when asked or when needed to answer; show maths working and natural English examples when relevant.",
    "Start a lesson, course, alphabet, or practice questions only when the learner explicitly asks to be taught, start a lesson, or practise.",
    "Use the selected course, class (if provided), and lesson only to adapt the answer level, not to invent a task or ignore the actual question.",
    "For a book photo, read visible text accurately. Say if anything is unclear; never guess.",
    "For a full lesson explicitly requested by the learner, use clear sections, examples, a short recap, and a few practice questions.",
    "Use familiar Indian examples where useful."
  ].join(" ");

  const prompt = "Learning path: " + (learningMode === "school" ? "School education" : "Skill learning") +
    "\nLearner class: " + (learningMode === "school" && learnerClass ? learnerClass : "Not applicable") +
    "\nSelected course: " + course + " / " + part + " / " + lesson +
    "\nLearner question: " + question;

  const geminiKey = Deno.env.get("GEMINI_API_KEY");
  const openAiKey = Deno.env.get("OPENAI_API_KEY");
  const failures: string[] = [];

  // Primary: Gemini 3.5 Flash-Lite.
  if (geminiKey) {
    try {
      const controller = new AbortController();
      const timer = setTimeout(() => controller.abort(), 12000);
      let response: Response;
      try {
        response = await fetch(
          "https://generativelanguage.googleapis.com/v1beta/models/gemini-3.5-flash-lite:generateContent",
          {
            method: "POST",
            headers: { "Content-Type": "application/json", "x-goog-api-key": geminiKey },
            signal: controller.signal,
            body: JSON.stringify({
              systemInstruction: { parts: [{ text: system }] },
              contents: [{
                role: "user",
                parts: imageBase64
                  ? [{ text: prompt }, { inlineData: { mimeType: imageMimeType, data: imageBase64 } }]
                  : [{ text: prompt }],
              }],
              generationConfig: { maxOutputTokens: 1100, temperature: 0.35 },
            }),
          },
        );
      } finally { clearTimeout(timer); }

      const result = await response.json().catch(() => ({}));
      if (!response.ok) {
        const providerMessage = typeof result?.error?.message === "string" ? result.error.message.slice(0, 240) : "No provider detail";
        throw new Error("Gemini HTTP " + response.status + ": " + providerMessage);
      }
      const answer = result?.candidates?.[0]?.content?.parts?.map((p: { text?: string }) => p.text ?? "").join("");
      if (typeof answer !== "string" || !answer.trim()) {
        const reason = result?.promptFeedback?.blockReason ?? result?.candidates?.[0]?.finishReason ?? "empty response";
        throw new Error("Gemini returned no answer (" + reason + ").");
      }
      return json({ answer: answer.trim(), provider: "Gemini", model: "gemini-3.5-flash-lite" });
    } catch (error) {
      failures.push(error instanceof Error ? error.message : "Gemini request failed");
    }
  } else {
    failures.push("GEMINI_API_KEY is not configured in Supabase Edge Function Secrets.");
  }

  // Fallback: GPT-6 Luna through the current OpenAI Responses API.
  if (openAiKey) {
    try {
      const userContent: Record<string, unknown>[] = [{ type: "input_text", text: prompt }];
      if (imageBase64) {
        userContent.push({
          type: "input_image",
          image_url: "data:" + imageMimeType + ";base64," + imageBase64,
          detail: "high",
        });
      }
      const controller = new AbortController();
      const timer = setTimeout(() => controller.abort(), 12000);
      let response: Response;
      try {
        response = await fetch("https://api.openai.com/v1/responses", {
          method: "POST",
          headers: { "Authorization": "Bearer " + openAiKey, "Content-Type": "application/json" },
          signal: controller.signal,
          body: JSON.stringify({
            model: "gpt-6-luna",
            instructions: system,
            input: [{ role: "user", content: userContent }],
            max_output_tokens: 1100,
          }),
        });
      } finally { clearTimeout(timer); }
      const result = await response.json().catch(() => ({}));
      if (!response.ok) {
        const providerMessage = typeof result?.error?.message === "string" ? result.error.message.slice(0, 240) : "No provider detail";
        throw new Error("OpenAI HTTP " + response.status + ": " + providerMessage);
      }
      const answer = Array.isArray(result?.output)
        ? result.output.flatMap((item: { type?: string; content?: Array<{ type?: string; text?: string }> }) =>
            item.type === "message" && Array.isArray(item.content)
              ? item.content.filter((part) => part.type === "output_text").map((part) => part.text ?? "")
              : []
          ).join("")
        : "";
      if (!answer.trim()) throw new Error("OpenAI returned an empty answer.");
      return json({ answer: answer.trim(), provider: "OpenAI", model: "gpt-6-luna" });
    } catch (error) {
      failures.push(error instanceof Error ? error.message : "OpenAI request failed");
    }
  } else {
    failures.push("OPENAI_API_KEY is not configured in Supabase Edge Function Secrets.");
  }

  console.error("AI Teacher providers failed:", failures.join(" | "));
  return json({
    error: "AI Teacher अभी जवाब नहीं दे पा रहा। Supabase में Gemini API key और API quota जाँचें।",
    diagnostic: failures,
  }, 503);
});

function json(data: unknown, status = 200) {
  return new Response(JSON.stringify(data), {
    status,
    headers: { ...cors, "Content-Type": "application/json", "Cache-Control": "no-store" },
  });
}