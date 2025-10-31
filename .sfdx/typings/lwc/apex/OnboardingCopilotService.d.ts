declare module "@salesforce/apex/OnboardingCopilotService.getSuggestions" {
  export default function getSuggestions(): Promise<any>;
}
declare module "@salesforce/apex/OnboardingCopilotService.getManagerEmails" {
  export default function getManagerEmails(param: {employeeIds: any}): Promise<any>;
}
declare module "@salesforce/apex/OnboardingCopilotService.sendManagerReminders" {
  export default function sendManagerReminders(param: {employeeIds: any, overrideEmails: any}): Promise<any>;
}
