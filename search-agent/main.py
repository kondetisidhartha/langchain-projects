from typing import List

from dotenv import load_dotenv
from langchain.agents import create_agent
from langchain.messages import HumanMessage
from langchain.tools import tool
from langchain_openai import ChatOpenAI
from langchain_tavily import TavilySearch
from pydantic import BaseModel, Field

load_dotenv()


class Source(BaseModel):
    """Schema for a source used by the agent"""

    url: str = Field(description="The URL of the source")


class AgentResponse(BaseModel):
    """Schema for agent response with answer and sources"""

    answer: str = Field(description="The agents answer to the query")
    sources: List[Source] = Field(
        default_factory=list,
        description="Sources used by the agent to give that answer",
    )


llm = ChatOpenAI(temperature=1, model="gpt-6-luna")
tools = [TavilySearch()]
agents = create_agent(tools=tools, model=llm, response_format=AgentResponse)


def main():
    result = agents.invoke(
        {
            "messages": HumanMessage(
                content="Search for 3 jobs of AI Engineer on LinkedIn in Hyderabad, Telangana?"
            )
        }
    )
    print(result)


if __name__ == "__main__":
    main()
